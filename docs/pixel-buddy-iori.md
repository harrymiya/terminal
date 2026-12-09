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

`extract_kof97.py <sheet.png>` 提取站立、行走×3、蹲、跳、拳、踢、出招、胜利姿势与暗黑大蛇薙紫炎层；洋红 `#FF00FF` 转为透明，全部居中对齐到 128×128 画布。

逻辑与超级玛丽完全一致（漫游、悬停冻结、左键进游戏、右键吓跑、语录气泡），仅替换贴图与动作表；八神上场时用本地招式台词。
