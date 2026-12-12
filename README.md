# kindleboard

Kindle 上的 KOReader 全屏看板：时钟、农历与节气、天气，以及飞书消息卡片。底部按钮可切换时钟和消息视图。

## 安装

把 `kindleboard.koplugin/` 放到 Kindle 的 `/mnt/us/koreader/plugins/` 下，然后重启 KOReader。在 **工具 → kindleboard → 打开全屏看板** 打开。升级时只替换插件目录，保留设备上的独立配置与收件箱。

## 飞书配置（不提交到 Git）

插件从 Kindle 的 `/var/local/koreader-feishu/` 读取配置，不从代码目录读取。仅在设备上创建私有目录（权限 `700`）和以下配置文件（权限 `600`）：

- `app.json`：`app_id` 和 `app_secret`，参考 `examples/app.example.json`。
- `config.json`：`chat_id`，参考 `examples/config.example.json`。

模板只有占位符。已配置的 Kindle 不需要重新填写。不要把真实值写进 Lua、Git 或命令行参数，也不要复制 token、消息缓存、收件箱或临时认证文件到仓库。
