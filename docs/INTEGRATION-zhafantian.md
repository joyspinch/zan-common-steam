# 示例：zhafantian 接入（供游戏会话参考，本模块不改游戏目录）

zhafantian 的成就定义在 `src/game/Meta.zan` 的 `Achievement`，共 35 个，ID 是 int 0..34，本地状态存在 `MetaData.ach`（`bool[]`）。

## build.sh

在 zanc 的源码参数里加上 `../common/steam/src`：

```
"$ZAN_HOME/build/zanc" src ../common/steam/src --auto-stdlib ...   （已实测：与 zhafantian 源码一起 --publish 编译通过）
```

## 代码

```csharp
using Steam;

// 启动
const uint APP_ID = 0u;   // TODO: 换成真实 AppID
Steam.InitOrRestart(APP_ID);
if (Steam.RestartRequested) { return; }
AchievementMap steamAch = AchievementMap.Sequential("ACH_", Achievement.Count);
steamAch.SyncFrom(meta.ach);              // 补推历史成就；统计未就绪时会排队
Steam.OnOverlayChanged = (bool on) => { if (on) { PauseGame(); } };

// 每帧
Steam.Pump();
if (Steam.QuitRequested) { SaveAndQuit(); }

// 游戏内解锁成就的地方（在设置 meta.ach[id] = true 的同一处）
steamAch.Unlock(id);

// 一局结束
Steam.SetStat("games_played", meta.gamesPlayed);
Steam.StoreStats();

// 退出
Steam.Shutdown();
```

## 语言

如果玩家没有手动选过语言，就跟随 Steam 的设置：

```csharp
string loc = Steam.Locale("");   // "zh-CN" / "en" / ""（未激活时为空）
if (loc != "" && !settings.HasLanguage) { Lang.Set(loc); }
```
