#!/bin/bash
#
# OpenWrt DIY script part 1 (Before Update feeds)
#

set -euo pipefail

# Remove unused custom feeds from upstream feeds.conf.default
sed -i '/luci-app-lucky/d' feeds.conf.default
sed -i '/luci-app-socat/d' feeds.conf.default

# Add official PassWall feeds (packages + luci)
echo 'src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main' >> feeds.conf.default
echo 'src-git passwall_luci https://github.com/Openwrt-Passwall/openwrt-passwall.git;main' >> feeds.conf.default
