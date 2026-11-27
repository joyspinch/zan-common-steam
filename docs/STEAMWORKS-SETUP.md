# Steamworks 后台配置（配合 common/steam）

后台菜单名以 Steamworks 合作伙伴站点当前界面为准。改完任何设置后都要在 **Publish** 页发布，否则不生效。

## 1. 成就（Stats & Achievements → Achievements）

- 每个成就填写 **API Name**（代码里 `Steam.Unlock` 用的名字）、显示名、描述（多语言）、已解锁和未解锁两张 256×256 图标，并设置是否隐藏。
- zhafantian：API 名用 `ACH_0` … `ACH_34`，与 `AchievementMap.Sequential("ACH_", 35)` 对应。显示名和描述取自 `zhafantian/src/game/Meta.zan` 的 `Achievement.Name/Desc`。
- 成就**不要**设置 "Set by: GS"（服务器写）。单机游戏用默认的 Client。
- 想显示进度条（如"累计打 50 局"），在成就上关联一个统计（Progress Stat），客户端只需更新该统计。也可以调用 `Steam.IndicateProgress` 主动弹出进度提示。

## 2. 统计（Stats & Achievements → Stats）

- 每个统计填写 **API Name**、类型（INT / FLOAT / AVGRATE）、默认值、可选的 Min/Max/MaxChange、是否 IncrementOnly，以及 "Set by" = Client。
- 类型必须与代码一致：`Steam.SetStat(name, int)` 对应 INT，`Steam.SetStat(name, float)` 对应 FLOAT。类型对不上时调用返回 false（测试里已覆盖）。
- AVGRATE 本模块未封装（需要 `UpdateAvgRateStat`），需要时再加。

## 3. 云存档：Steam Auto-Cloud（Steam Cloud 页）

Auto-Cloud 不需要写代码：Steam 在游戏启动前下载、退出后上传指定目录下的文件。

**依赖**：存档必须放在用户目录。`common/platform` 的 `AppPaths` 已统一路径：

| 平台 | AppPaths.Root() | 存档 AppPaths.Saves() |
|---|---|---|
| Windows | `%APPDATA%\<Studio>\<Game>` | `…\saves\*.sav` |
| macOS | `~/Library/Application Support/<Game>` | `…/saves/*.sav` |
| Linux | `$XDG_DATA_HOME/<Game>`，未设置时为 `~/.local/share/<Game>` | `…/saves/*.sav` |

**步骤**：

1. **Steam Cloud Settings**：设置 Byte quota per user（单机存档 10 MB 足够）和 Number of files allowed per user（例如 50）。
2. **Root Paths** 加一条（以 Windows 为基准）：
   | Root | Subdirectory | Pattern | OS | Recursive |
   |---|---|---|---|---|
   | `WinAppDataRoaming` | `<Studio>/<Game>/saves` | `*.sav` | All OSes | 否 |
3. **Root Overrides**：让 macOS 和 Linux 映射到各自目录。注意它们的路径里没有 `<Studio>` 层，所以要替换路径：
   | Original Root | OS | New Root | Add/Replace Path |
   |---|---|---|---|
   | `WinAppDataRoaming` | macOS | `MacAppSupport` | 替换 `<Studio>/<Game>` → `<Game>` |
   | `WinAppDataRoaming` | Linux + SteamOS | `LinuxXdgDataHome` | 替换 `<Studio>/<Game>` → `<Game>` |

   `LinuxXdgDataHome` 由 Steam 解析为 `$XDG_DATA_HOME`，未设置时为 `~/.local/share`，与 AppPaths 的规则一致。
4. **只同步 `*.sav`**。`SafeSave` 产生的 `.bak` 和 `.tmp` 只是本地恢复用，**不要同步**，否则会引起无意义的冲突。`settings.json`（分辨率、按键等本机设置）和 `logs/`、`cache/` 也不要同步。
5. 发布后用两台机器验证（见 README 真机验证清单）。

**不要混用**：同一个文件要么交给 Auto-Cloud，要么用 `SteamCloud.Write/Read`（ISteamRemoteStorage API），不能两者都用。

**迁移**：zhafantian 现在的存档在 `~/.zhafantian/profile.txt`，不在上表的目录里。接入 Auto-Cloud 前，游戏要先改用 `AppPaths`，并在首次启动时把旧档迁移过去（由游戏侧负责）。

## 4. 其它与本模块相关的设置

- **Installation → General**：Windows 可执行文件、macOS `.app`、Linux 可执行文件的启动项。`steam_api64.dll`、`libsteam_api.dylib`、`libsteam_api.so` 放在可执行文件旁边（macOS 放 `.app` 内）。
- **DRM**：不需要使用 Steam DRM wrapper。启动时调用 `Steam.InitOrRestart`，玩家绕过 Steam 直接打开 exe 时，游戏会经 Steam 重新启动。
- **支持的语言**（Store → Supported Languages）：`Steam.Language` 返回玩家在 Steam 里为本游戏选择的语言，只会是这里勾选过的语言之一。
- **Steam Deck 兼容性**：本模块的 `Steam.IsSteamDeck` 可用来调整默认 UI 缩放。
- **测试 AppID**：开发期可以用 480（Spacewar）验证加载和初始化，但成就要用自己的 AppID 测。
