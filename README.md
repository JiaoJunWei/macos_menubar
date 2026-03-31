# NotchWallpaper - 无刘海壁纸工具

一键处理图片顶部黑边，隐藏 macOS 刘海。

## 安装步骤

### 1. 安装命令行工具

```bash
./install.sh
```

这会编译并把 `notchwall` 安装到 `/usr/local/bin/`。

### 2. 安装右键菜单服务

双击 `Set No Notch Wallpaper.workflow` 文件，然后点击「安装」。

或者手动复制：
```bash
cp -r "Set No Notch Wallpaper.workflow" ~/Library/Services/
```

### 3. 重启 Finder（让右键菜单生效）

```bash
killall Finder
```

## 使用方法

### 方式一：右键菜单（推荐）

1. 在 Finder 中选中任意图片
2. 右键点击 → 「服务」→ 「设为无刘海壁纸」
3. 工作流会先清理旧文件，再把图片复制到 `~/Pictures/NoNotchWallpaper/` 并重命名
4. 在该目录生成处理结果并自动设为壁纸（默认输出名：`wallpaper_notch.<扩展名>`，自动模式下有刘海则中间纯黑两侧渐变，无刘海则按菜单栏高度整条渐变）

### 方式二：命令行

```bash
# 默认自动检测屏幕安全区高度
notchwall wallpaper.jpg

# 开启全宽绚彩渐变（从刘海中心向两侧连续变化）
notchwall wallpaper.jpg --fade

# 调整渐变速度（0=最开始慢速, 1=快速, 默认 0.5）
notchwall wallpaper.jpg --fade --fade-speed 0.5

# 固定 38px 黑边（含菜单栏）
notchwall wallpaper.jpg --menu

# 自定义高度
notchwall wallpaper.jpg -h 50 -o output.jpg
```

## 工作原理

1. 接收选中的图片文件
2. 清理 `~/Pictures/NoNotchWallpaper/` 下同名旧文件
3. 复制原图到固定目录并重命名为 `wallpaper_source.<扩展名>`
4. 优先按系统 safe area 自动计算顶部区域高度；有刘海时使用刘海安全区，无刘海时回退为菜单栏高度（可手动覆盖）
5. 生成 `wallpaper_notch.<扩展名>` 并设置为桌面壁纸

## 卸载

```bash
# 删除命令行工具
rm /usr/local/bin/notchwall

# 删除右键菜单
rm -rf ~/Library/Services/Set\ No\ Notch\ Wallpaper.workflow
```

## 文件说明

| 文件 | 说明 |
|------|------|
| `notchwall` | 命令行工具，处理图片 |
| `Set No Notch Wallpaper.workflow` | 右键菜单服务 |
| `install.sh` | 安装脚本 |
| `Package.swift` | Swift 包配置 |
| `Sources/NotchWallpaper/main.swift` | 源代码 |
