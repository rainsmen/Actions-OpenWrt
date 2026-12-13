#!/bin/bash
#
# OpenWrt DIY script part 2 (After Update feeds, Before Install feeds)
#

set -euo pipefail

# 1. Upgrade Go toolchain to 1.26.x (required by sing-box 1.14.x)
rm -rf feeds/packages/lang/golang
git clone --depth 1 -b 26.x https://github.com/sbwml/packages_lang_golang feeds/packages/lang/golang

# 2. Remove stale PassWall & proxy packages from immortalwrt feeds to avoid conflicts
rm -rf feeds/luci/applications/luci-app-passwall
for pkg in chinadns-ng dns2socks geoview hysteria ipt2socks microsocks naiveproxy \
           shadow-tls shadowsocks-rust shadowsocksr-libev simple-obfs sing-box \
           smartdns tcping v2ray-geodata v2ray-plugin xray-core xray-plugin; do
  rm -rf "feeds/packages/net/$pkg"
done

# 3. Clone luci-app-tailscale
rm -rf package/luci-app-tailscale
git clone --depth 1 https://github.com/asvow/luci-app-tailscale package/luci-app-tailscale

# 4. P0-1: Fix KJ30-N unnecessary Factory MTD rewrite & broken sed quoting in 02_network
python3 - <<'PYEOF'
from pathlib import Path
import re

p = Path("target/linux/mediatek/mt7981/base-files/etc/board.d/02_network")
text = p.read_text(encoding="utf-8")

pattern = re.compile(
    r'(\t\*kj,kj30-n\*\)\n'
    r'\t\tlan_mac=\$\(mtd_get_mac_binary Factory 0x2A\)\n'
    r'\t\twan_mac=\$\(mtd_get_mac_binary Factory 0x24\)\n'
    r'\t\tlabel_mac=\$wan_mac\n)'
    r'\t\tlocal wifi_mac="\$\(mtd_get_mac_binary Factory 0x04\)"\n'
    r'\t\tmtk_facrory_write_mac "Factory" 4 \$wifi_mac[ \t]*\n'
    r'(\t\tlocal wifi_mac="\$\(macaddr_add \$lan_mac 1\)"\n)'
    r"\t\tsed -i '/MacAddress=\$wifi_mac/d' /etc/wireless/mediatek/mt7981\.dbdc\.b0\.dat\n"
    r'(\t\techo "MacAddress=\$wifi_mac" >> /etc/wireless/mediatek/mt7981\.dbdc\.b0\.dat\n'
    r'\t\twifi_mac="\$\(macaddr_add \$lan_mac 2\)"\n)'
    r"\t\tsed -i '/MacAddress=\$wifi_mac/d' /etc/wireless/mediatek/mt7981\.dbdc\.b1\.dat\n"
    r'(\t\techo "MacAddress=\$wifi_mac" >> /etc/wireless/mediatek/mt7981\.dbdc\.b1\.dat\n'
    r'\t\t;;\n)'
)

replacement = (
    r'\1'
    r'\2'
    "\t\tsed -i '/^MacAddress=/d' /etc/wireless/mediatek/mt7981.dbdc.b0.dat\n"
    r'\3'
    "\t\tsed -i '/^MacAddress=/d' /etc/wireless/mediatek/mt7981.dbdc.b1.dat\n"
    r'\4'
)

new_text, count = pattern.subn(replacement, text)
assert count == 1, f"Expected to patch 1 kj,kj30-n block in {p}, got {count}"
# Verify kj,kj30-n block no longer invokes mtk_facrory_write_mac
kj_block = new_text.split("*kj,kj30-n*)", 1)[1].split(";;", 1)[0]
assert "mtk_facrory_write_mac" not in kj_block, "mtk_facrory_write_mac still present in kj,kj30-n block!"
p.write_text(new_text, encoding="utf-8")
print("Patched 02_network kj,kj30-n block successfully:")
print("*kj,kj30-n*)" + kj_block + ";;")
PYEOF

# 5. Set Argon as default LuCI theme
python3 - <<'PYEOF'
from pathlib import Path

p = Path("feeds/luci/modules/luci-base/root/etc/config/luci")
text = p.read_text(encoding="utf-8")
old = "option mediaurlbase /luci-static/bootstrap"
new = "option mediaurlbase /luci-static/argon"
assert old in text, f"Expected '{old}' in {p}"
p.write_text(text.replace(old, new, 1), encoding="utf-8")
print("Set default LuCI mediaurlbase to /luci-static/argon")
PYEOF

# 6. Set default LAN IP to 192.168.30.1 and hostname to KJ30-N
python3 - <<'PYEOF'
from pathlib import Path

p = Path("package/base-files/files/bin/config_generate")
text = p.read_text(encoding="utf-8")

old_ip = 'lan) ipad=${ipaddr:-"192.168.6.1"} ;;'
new_ip = 'lan) ipad=${ipaddr:-"192.168.30.1"} ;;'
assert old_ip in text, f"Expected '{old_ip}' in {p}"
text = text.replace(old_ip, new_ip, 1)

old_host = "set system.@system[-1].hostname='ImmortalWrt'"
new_host = "set system.@system[-1].hostname='KJ30-N'"
assert old_host in text, f"Expected '{old_host}' in {p}"
text = text.replace(old_host, new_host, 1)

p.write_text(text, encoding="utf-8")
print("Updated default LAN IP (192.168.30.1) and hostname (KJ30-N)")
PYEOF
