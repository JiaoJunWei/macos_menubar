#!/bin/bash

INSTALL_DIR="/usr/local/bin"
BINARY_NAME="notchwall"

echo "Installing notchwall..."

# 构建 Release 版本
swift build -c release 2>/dev/null

if [ ! -f ".build/release/$BINARY_NAME" ]; then
    echo "Build failed!"
    exit 1
fi

# 检查是否有权限写入 /usr/local/bin
if [ ! -w "$INSTALL_DIR" ]; then
    echo "Need sudo permission to install to $INSTALL_DIR"
    sudo cp ".build/release/$BINARY_NAME" "$INSTALL_DIR/"
else
    cp ".build/release/$BINARY_NAME" "$INSTALL_DIR/"
fi

echo "✅ notchwall installed to $INSTALL_DIR/$BINARY_NAME"
echo ""
echo "Usage:"
echo "  notchwall wallpaper.jpg           # 默认自动检测高度"
echo "  notchwall wallpaper.jpg --menu    # 38px 黑边（含菜单栏）"
echo "  notchwall wallpaper.jpg --fade    # 全宽绚彩渐变"
echo "  notchwall wallpaper.jpg --fade --fade-speed 0.5  # 渐变速度"
echo "  notchwall wallpaper.jpg -h 50     # 手动指定 50px 黑边"
