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

# 4. P0-1: Fix KJ30-N unnecessary Factory MTD rewrite & broken sed quoting in 02_network (Kernel 5.4 only)
python3 - <<'PYEOF'
from pathlib import Path
import re

p = Path("target/linux/mediatek/mt7981/base-files/etc/board.d/02_network")
if not p.exists():
    print(f"Skipping 5.4 Factory MTD patch ({p} not present)")
else:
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

# 4b. Backport padavanonly fcb499da (6.6 only): reset sent_ppd for each RX packet in mtk_poll_rx()
python3 - <<'PYEOF'
from pathlib import Path

p = Path("target/linux/mediatek/patches-6.6/9999-02-mtk_enhance.patch")
if not p.exists():
    print(f"Skipping 6.6 sent_ppd patch ({p} not present)")
else:
    text = p.read_text(encoding="utf-8")
    if "\t\tint mac = 0;\n+\t\tint sent_ppd = 0;\n" in text:
        print(f"{p} already has per-packet sent_ppd initialization")
    else:
        old_hunk = (
            "@@ -2445,6 +2447,7 @@\n"
            " \tint done = 0, bytes = 0;\n"
            " \tdma_addr_t dma_addr = DMA_MAPPING_ERROR;\n"
            " \tint ppe_idx = 0;\n"
            "+\tint sent_ppd = 0;\n"
            " \n"
            " \tif (unlikely(!ring))\n"
            " \t\tgoto rx_done;"
        )
        new_hunk = (
            "@@ -2462,6 +2464,7 @@\n"
            " \t\tstruct net_device *netdev;\n"
            " \t\tu32 hash, reason;\n"
            " \t\tint mac = 0;\n"
            "+\t\tint sent_ppd = 0;\n"
            " \n"
            " \t\tidx = NEXT_DESP_IDX(ring->calc_idx, ring->dma_size);\n"
            " \t\trxd = ring->dma + idx * eth->soc->rx.desc_size;"
        )
        assert text.count(old_hunk) == 1, f"Expected 1 sent_ppd hunk in {p}, got {text.count(old_hunk)}"
        text = text.replace(old_hunk, new_hunk, 1)
        text = text.replace(" \t\tnapi_gro_receive(napi, skb);\n \t\t\n", " \t\tnapi_gro_receive(napi, skb);\n \n", 1)
        p.write_text(text, encoding="utf-8")
        print(f"Backported per-packet sent_ppd fix into {p}")
PYEOF

# 4c. Fix turboacc init.d infinite recursion in stop_service() (5.4 & 6.6)
python3 - <<'PYEOF'
from pathlib import Path
import re

p = Path("package/mtk/applications/luci-app-turboacc-mtk/root/etc/init.d/turboacc")
if not p.exists():
    print(f"Skipping turboacc stop_service fix ({p} not present)")
else:
    text = p.read_text(encoding="utf-8")
    fixed_fn = "stop_service() {\n\treturn 0\n}"
    if fixed_fn in text:
        print(f"{p} stop_service() already fixed")
    else:
        new_text, count = re.subn(r"stop_service\(\)\s*\{\s*stop\s*\}", fixed_fn, text)
        assert count == 1, f"Expected 1 stop_service() in {p}, got {count}"
        p.write_text(new_text, encoding="utf-8")
        print(f"Fixed infinite-recursion stop_service() in {p}")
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

# 6. Set default LAN IP to 192.168.30.1 and hostname to KJ30-N (5.4 & 6.6 compatible)
python3 - <<'PYEOF'
from pathlib import Path

p = Path("package/base-files/files/bin/config_generate")
text = p.read_text(encoding="utf-8")

old_ip = 'ipad=${ipaddr:-"192.168.6.1"}'
new_ip = 'ipad=${ipaddr:-"192.168.30.1"}'
assert text.count(old_ip) == 1, f"Expected 1 '{old_ip}' in {p}, got {text.count(old_ip)}"
text = text.replace(old_ip, new_ip, 1)

old_host = "set system.@system[-1].hostname='ImmortalWrt'"
new_host = "set system.@system[-1].hostname='KJ30-N'"
assert old_host in text, f"Expected '{old_host}' in {p}"
text = text.replace(old_host, new_host, 1)

p.write_text(text, encoding="utf-8")
print("Updated default LAN IP (192.168.30.1) and hostname (KJ30-N)")
PYEOF
