# common/steam — Zan 游戏的 Steamworks 原生绑定

纯 Zan 代码，不改 `zan-lang`。运行时用 `Interop.Load` 加载 `steam_api64.dll` / `libsteam_api.dylib` / `libsteam_api.so`，不在链接期依赖它。函数签名按 Steamworks flat C API（`steam_api_flat.h`）手写。异步回调走 `SteamAPI_ManualDispatch_*` 轮询，不需要 C 回调 Zan。

**降级保证**：找不到库、库里缺符号、Steam 客户端没开或 `SteamAPI_InitFlat` 失败时，`Steam.Active == false`，所有 API 都变成空操作，游戏照常运行。非 Steam 渠道和开发期不需要任何改动。

| 文件 | 内容 |
|---|---|
| `src/Steam.zan` | 门面：Init / Pump / Shutdown、成就、统计、Overlay、语言、Deck |
| `src/SteamFlat.zan` | flat API 委托、符号解析（含接口版本回退）、回调 ID 与结构体偏移（附推导依据） |
| `src/SteamCloud.zan` | 可选的 `ISteamRemoteStorage` 读写（首选 Auto-Cloud） |
| `src/AchievementMap.zan` | 游戏内成就 ID → Steam API 名映射 |
| `src/SteamLanguage.zan` | Steam 语言码 → 区域码（`schinese` → `zh-CN`） |
| `docs/STEAMWORKS-SETUP.md` | Steamworks 后台需要配置的内容（成就、统计、Auto-Cloud 路径） |
| `docs/INTEGRATION-zhafantian.md` | 以 zhafantian 为例的接入代码 |
| `tests/` | 假的 steam_api 动态库 + Zan 测试（`tests/run.sh`） |

## 接入步骤

1. **构建**：把 `../common/steam/src` 加到游戏 `build.sh` 的 zanc 源码参数里，与 `../common/kit` 并列：
   ```
   "$ZAN_HOME/build/zanc" client/src ../common/kit ../common/steam/src --auto-stdlib ...
   ```
   只传 `src/`，不要传 `tests/`。
2. **代码**（`using Steam;`）：
   ```csharp
   // 启动（窗口创建前后都可以）。发行版用 InitOrRestart，开发期用 Init。
   if (!Steam.InitOrRestart(APP_ID) && Steam.RestartRequested) { return; }  // Steam 会重新拉起游戏
   Steam.OnOverlayChanged = (bool on) => { if (on) { game.Pause(); } };

   // 主循环每帧
   Steam.Pump();
   if (Steam.QuitRequested) { SaveAndExit(); }

   // 游戏逻辑
   Steam.Unlock("ACH_WIN");                 // 弹窗在下一次 Pump 提交后出现
   Steam.SetStat("games_played", n);        // 只改本地缓存
   Steam.StoreStats();                      // 关卡结束时调用一次，下一次 Pump 上传
   string loc = Steam.Locale("zh-CN");      // 首次启动时用来选默认语言

   // 退出
   Steam.Shutdown();                        // 未上传的统计会先提交
   ```
   - 统计还没从 Steam 拉到时（启动后的前几帧），`Unlock` 和 `SetStat` 会排队，拉到后自动补发，不会丢。
   - `StoreStats` 被合并到 `Pump` 里，一帧最多调用一次。不要每帧调用 `Steam.StoreStats()`。
   - 调试用的 `DebugClearAchievement` / `DebugResetAll` 要先设 `Steam.DebugApi = true` 才生效，发行版不要打开。
   - 诊断信息看 `Steam.Status`（降级原因）、`Steam.Log`（最近 256 条），或设 `Steam.Verbose = true` 打到控制台。
3. **成就映射**（游戏内 ID 和 Steam API 名不同时用）：
   ```csharp
   AchievementMap ach = AchievementMap.Sequential("ACH_", 35);   // 0..34 → ACH_0..ACH_34
   ach.SyncFrom(meta.ach);   // 启动后补推本地已得成就（幂等，已解锁的不会重复弹窗）
   ach.Unlock(id);
   ```
   也可以用 `AchievementMap.Parse("first_win=ACH_WIN\n...")` 从文本建表。`ach.MissingOnSteam()` 列出后台没定义的 API 名（真机核对用）。
4. **打包时放库文件**（库来自 Steamworks SDK 的 `redistributable_bin/`，不要提交进仓库）：
   - Windows：`steam_api64.dll` 放在 exe 同目录。
   - macOS：`libsteam_api.dylib` 放在 `.app/Contents/MacOS/` 或 `Contents/Frameworks/`。
   - Linux：`libsteam_api.so` 放在可执行文件同目录。

   搜索顺序：`Steam.LibraryPath` → 环境变量 `ZAN_STEAM_LIB` → 可执行文件同目录 → （macOS）`../Frameworks` → 裸文件名，由系统加载器决定。
5. **开发期运行**：在工作目录放 `steam_appid.txt`，内容是 AppID（测试可以用 480 Spacewar），并开着 Steam 客户端。发行包里**不要**带 `steam_appid.txt`。

## 设计要点

- **ABI**：`bool` 按 1 字节读，`float` 按单精度，`uint64` 用 `ulong`，`const char*` 返回值用 `nint` 接住再拷贝成字符串。出参用 `NativeMemory` 临时缓冲。这些在 macOS arm64 上实测过，`--publish --link-mode static` 构建也测过。
- **结构体**：不定义 Zan 结构体，只按偏移读字段。回调结构体在 Windows 上是 `pack(8)`，其他平台是 `pack(4)`。代码只读取两种打包下偏移相同的字段，推导写在 `SteamFlat.zan` 的 `SteamCb` 注释里。`CallbackMsg_t` 读取偏移 4 / 8 / 16，缓冲区按 32 字节分配。
- **接口版本**：`ISteamUserStats` 依次尝试 v013 → v012 → v011。v013 起统计由 `SteamAPI_Init` 自动请求；v012 及更早版本会手动调用 `RequestCurrentStats`。初始化优先用 `SteamAPI_InitFlat`（SDK ≥ 1.58），没有时退回 `SteamAPI_Init`。缺少 ManualDispatch 导出则整体降级。
- **`SteamAPICallCompleted_t`（703）**：通用排空，调用 `GetAPICallResult` 后丢弃结果。目前没有用到 CallResult 型 API，以后加排行榜之类的功能时在这里分发。
- **线程**：只在主线程调用。

## 测试（`tests/run.sh`）

```bash
common/steam/tests/run.sh
```

用 clang 编译 `tests/fake_steam_api.c`，得到两个假库：新 SDK 形态（`InitFlat` + v013）和旧 SDK 形态（`SteamAPI_Init` + v012 + `RequestCurrentStats`）。另编一个没有任何 Steam 符号的空库。测试程序用和游戏相同的 `--publish --link-mode static` 构建，每个用例一个进程：

| 用例 | 验证内容 |
|---|---|
| `nolib` / `default` | 库不存在（指定路径、默认搜索）→ 降级；全部 API 安全返回失败值；Shutdown 可重复调用 |
| `nosym` | 库存在但没有 Steam 符号 → 降级 |
| `initfail` | `InitFlat` 返回 2 → 降级，错误串透出到 `Status`，之后不调用任何 ManualDispatch 或 Shutdown |
| `restart` | `RestartAppIfNecessary` 返回 true → `RestartRequested`，不调用 Init |
| `happy` | 调用顺序（Restart → InitFlat → MD_Init → GetHSteamPipe）；统计到达前排队、去重，到达后重放；StoreStats 合并到 Pump；int/float 统计往返；未定义成就返回 false；Overlay 开/关事件去重、一帧多回调；703 排空在 Free 之前；704 QuitRequested；调试 API 守卫；映射表（Sequential / Parse / SyncFrom / MissingOnSteam）；云存档读写（含 UTF-8、空文件、删除、用户关闭云）；Shutdown 前提交脏统计；Shutdown 后零原生调用；协议检查（不调用 RunCallbacks、每个回调都 Free、self 指针正确） |
| `old` | 旧 SDK 路径 |
| `envlib` | `ZAN_STEAM_LIB` 覆盖 |

假库会记录每次调用的 trace，测试据此断言调用顺序。另外用 `--check-leaks` 构建跑过 `happy`，没有泄漏报告。

## 真机验证清单（拿到 SDK 和 AppID 后）

以下几项 mock **证明不了**，必须用真库加真 Steam 客户端逐条打勾：

**符号与 ABI**
- [ ] 用 `nm -gU libsteam_api.dylib`、`objdump -T libsteam_api.so`、`dumpbin /exports steam_api64.dll` 确认 `SteamFlat.Resolve()` 里的每个符号都存在。重点确认 `SteamAPI_InitFlat`，以及接口访问器的版本号 `SteamUserStats_v013`、`SteamUtils_v010`、`SteamApps_v008`、`SteamRemoteStorage_v016`。版本号不一致时，在 `First(...)` 里加上新版本名。
- [ ] 对照 SDK 的 `steam_api_flat.h` 逐个核对 `SteamFlat.zan` 顶部委托的参数类型，特别是 `GetAPICallResult` 的参数顺序、`IndicateAchievementProgress` 的 uint32。
- [ ] 对照 SDK 头文件核对 `SteamCb` 里的回调 ID（331 / 703 / 704 / 1101 / 1102 / 1103），以及 `CallbackMsg_t`、`UserStatsReceived_t`、`GameOverlayActivated_t`、`SteamAPICallCompleted_t` 的字段顺序。
- [ ] 三平台各跑一次：Windows x64、macOS arm64 加 x64（Rosetta）、Linux x64 / Steam Deck。目前 ABI 只在 macOS arm64 上实测过。

**功能**
- [ ] 带 `steam_appid.txt=480` 跑起来后，`Steam.Status == "active"`，`Steam.AppId == 480`。
- [ ] `StatsReady` 在几帧内变为 true。新账号首次运行时，留意 `UserStatsReceived_t` 的 eResult 是否为 2（Fail），以及此时 `SetAchievement` 能否成功。代码把 eResult 2 也当作"已拉取"，以写入返回值为准。
- [ ] 用自己的 AppID 解锁一个成就：弹窗出现，Steam 个人资料可见，`UserStatsStored` 回调 eResult 为 1。
- [ ] `ach.MissingOnSteam()` 返回空，说明后台 35 个成就都已定义。
- [ ] int / float 统计写入后重启游戏，能读回相同的值。
- [ ] `Steam.Language` 随 Steam 客户端里的游戏语言设置变化。
- [ ] Steam 客户端退出时，`QuitRequested` 变为 true。
- [ ] 不开 Steam、删掉库、只删 `steam_appid.txt` 这几种情况下游戏都能正常启动（降级）；发行包用 `InitOrRestart` 时会被 Steam 重新拉起。
- [ ] Auto-Cloud：A 机存档 → 同步 → B 机（最好是另一个操作系统）读到同一份存档；两台机器都离线改档后，冲突对话框出现。

**Overlay（风险未知，单独留一天）**
- [ ] **Windows**：Zan 有两条 present 路径。OpenGL 路径（`gui_gl_context.c` 的 `wglSwapBuffers`）Overlay 应该能 hook。GDI 软件光栅路径（`gui_runtime_present.c` 的 `BitBlt` / `StretchDIBits`，以及 `UpdateLayeredWindow` 分层窗口）**Overlay 无法注入**。要确认游戏在 Windows 上实际走的是哪条路径；如果是 GDI，Shift+Tab 不会出现，`OverlayEnabled` 为 false。
- [ ] **macOS**：后端是 Metal（`gui_metal_backend.m`）。确认 Steam Overlay 能注入当前客户端版本的 Metal 应用。公证版启用了 hardened runtime，需要实测 `com.apple.security.cs.disable-library-validation` 和 `com.apple.security.cs.allow-dyld-environment-variables` 两个 entitlement 是否必需（Overlay 通过 dylib 注入）。没有它们时，Overlay 和加载 Valve 签名的 `libsteam_api.dylib` 都可能失败。这项需要和 `tools/release` 的签名脚本对齐。
- [ ] **Linux / Deck**：GLX 路径；在 Steam Linux Runtime 容器里测。
- [ ] Shift+Tab 打开、关闭 Overlay 时，`OnOverlayChanged` 回调触发，游戏暂停。
- [ ] 成就弹窗出现在游戏画面上，而不只是 Steam 客户端通知。
- 如果 Overlay 无法注入：成就、统计、云存档都不受影响，只是游戏内看不到 Shift+Tab 和弹窗。Steam 上架不强制要求 Overlay，但商店里"Steam 成就"的体验会打折扣。

**打包**
- [ ] macOS `.app` 里的 `libsteam_api.dylib` 和可执行文件一起用 Developer ID 重签名后，`Interop.Load` 能加载。
- [ ] Windows 和 Linux 安装目录只读时，正常运行（本模块不写安装目录）。

## 已知限制

- 只覆盖单机买断游戏需要的部分：没有排行榜、DLC、多人大厅、Steam Input 和 Workshop。联机大厅已有 `zan-lang/packages/Zan.Sdk.Steam/SteamNative.zan`，那个模块用 `RunCallbacks`，不用 ManualDispatch，两个模块不要混用。
- 回调只在 `Pump()` 里派发，忘记每帧调用会导致成就弹窗延迟、Overlay 事件丢失。
