# 顶栏小人：拳皇 '97 八神庵替班超级玛丽

本次改动位于用户配置目录（非本仓库）：

- `~/.config/omarchy/plugins/musk.pixel-mario/` — 漫游小人插件，新增八神庵角色、随机动作、定时替班、共享控制状态。
- `~/.config/omarchy/plugins/musk.pixel-control/` — 收起托盘组里的「八」图标按钮，左键换人、右键菜单（切换人物 / 轮换开关 / 间隔 / 关闭小人）。
- `~/.config/omarchy/shell.json` — 把 `musk.pixel-control` 加入 `bar.layout.tray`（收起的分组）。

共享状态：`~/.local/state/omarchy/pixel-mario/control.json`

```json
{"character":"iori","hidden":false,"autoRotate":true,"shiftMinutes":10}
```

## 动画帧来源（1:1 原版像素）

八神贴图不是手绘，而是公开 KOF97 精灵拆解图逐帧提取：

- https://www.spriters-resource.com/neo_geo_ngcd/thekingoffighters97/asset/274005
- 备用：https://web.archive.org/web/20261206132803id_/https://www.spriters-resource.com/media/assets/271/274005.png

`extract_kof97.py <sheet.png>` 按完整序列提取 146 帧（选帧坐标见插件内 `kof97-cells.json`）：站立/蹲循环、行走、奔跑、冲刺、跳跃、飞踹、拳、高/低/背踢、暗黑大蛇薙（掌击+紫炎）、地面爆发、胜利、嘲讽、跪地、转身、滑行、闇払い突进、翻滚、空中拳/踢。洋红 `#FF00FF` 转为透明，原生像素不缩放、统一 164×142 画布脚底对齐，不忽大忽小；显示 1.2 倍栏高、脚底贴下边缘，站立头顶留小边距，跳跃出界允许。

动作规律：出招按起手→命中→收招播完（顿帧+650ms 站立过渡），循环动作短停留，同一动作不连续重复；行走步频跟地速同步；只有行走/奔跑/冲刺/滑行/翻滚/飞踹/空中攻击能水平平移，普通跳跃纯垂直，静止动作速度瞬间归零、原地不动；画面朝向始终与行进方向一致（原图朝左，按方向水平镜像翻转）。配比上行走、奔跑、飞踹、大蛇薙与摆 pose 权重更高。

漫游、悬停冻结、左键进游戏、右键吓跑、语录气泡与超级玛丽共用同一逻辑；八神上场时用本地招式台词。定时替班（默认每 10 分钟）与托盘「八」图标控制均已启用。

绝招同步换壁纸：仅真正的必杀「暗黑大蛇薙·地面爆发」触发（掌击紫炎等普通必杀不触发），从本地 Bing 缓存随机换一张、静默生效、45 秒全局冷却。

全量帧核查（`extract_all_frames.py`，输出在插件 `assets/all-frames/`，共 1235 个连通块含 manifest）：该拆解图已是 ROM 原版全帧，完整动作帧即已编入序列的 433 格；其余为跨格碎片、小特效（尘土/粒子）与受击/起身姿势，无遗漏的完整战斗序列。ROM 直出与本图同源不会多出帧（大蛇八神是另一张独立拆解图）。
