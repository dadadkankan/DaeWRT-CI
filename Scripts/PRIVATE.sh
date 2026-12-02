#!/bin/bash
#在生成 .config 前删除 qualcommax 目标默认包中的非必需项。
#本脚本由 Scripts/Packages.sh 从 wrt/package/ 目录 source。
set -e
MAKEFILE="../target/linux/qualcommax/Makefile"
if [ -f "$MAKEFILE" ]; then
PYTHON=python3
command -v python3 >/dev/null 2>&1 || PYTHON=python
"$PYTHON" - "$MAKEFILE" <<'PY'
import re, sys
path=sys.argv[1]
text=open(path,encoding='utf-8').read()
remove={
    'autocore','automount','cpufreq','e2fsprogs','f2fs-tools','losetup',
    'uboot-envtools','kmod-fs-ext4','kmod-fs-f2fs','kmod-usb-serial-qualcomm',
    'kmod-usb3','kmod-usb-dwc3','kmod-usb-dwc3-qcom'
}
pat=re.compile(r'(DEFAULT_PACKAGES\s*\+=\s*\\\n)(.*?)(?=\n\n)',re.S)
def trim(m):
    body=m.group(2)
    for pkg in remove:
        body=re.sub(r'(?<![A-Za-z0-9_.-])'+re.escape(pkg)+r'(?![A-Za-z0-9_.-])','',body)
    body=re.sub(r'[ \t]+',' ',body)
    body=re.sub(r' *\n[ \t]*','\n\t',body)
    return m.group(1)+body
new,n=pat.subn(trim,text,count=1)
if n:
    open(path,'w',encoding='utf-8').write(new)
    print('AX5-VPN: trimmed qualcommax DEFAULT_PACKAGES')
else:
    print('AX5-VPN: DEFAULT_PACKAGES block not found; skipped')
PY
fi

#启动参数补丁：让板级 DTB 的 bootargs-append 与已知可启动 transition 一致，带
#  swiotlb=1 coherent_pool=2M。
#2026-12-01 第三轮（transition A/B 成功）：追加机制已真机闭环——transition 运行时
#  /proc/cmdline = chosen/bootargs + chosen/bootargs-append，且静态 512MiB 的
#  /memory 被 U-Boot fixup 改成真机 256MiB。本补丁的字符串已逐字进入 20261201 镜像，
#  所以启动参数不再是失败嫌疑，这段保持不动。
#剩下的嫌疑在无串口无法离线判定：qca-nss-dp 是否按 DT label 生成 lan1..lan3/wan、
#  6.18+NSS 在 256MiB 上的内存 profile、DTB 缺 /memory（低概率）。
#源码 target/linux/qualcommax/dts/ipq6000-xiaomi.dtsi 原值为：
#  bootargs-append = " root=/dev/ubiblock0_1";
#这里只补这两个参数，不引入其它变量。
DTS_ROOT="../target/linux/qualcommax"
if [ -d "$DTS_ROOT" ]; then
PYTHON=python3
command -v python3 >/dev/null 2>&1 || PYTHON=python
"$PYTHON" - "$DTS_ROOT" <<'PY'
import os, re, sys
root = sys.argv[1]
ADD = " swiotlb=1 coherent_pool=2M"
changed = []
for dirpath, _, files in os.walk(root):
    for fn in files:
        if not fn.endswith((".dts", ".dtsi")):
            continue
        p = os.path.join(dirpath, fn)
        try:
            t = open(p, encoding="utf-8").read()
        except Exception:
            continue
        if "ubiblock0_1" not in t:
            continue
        def fix(line):
            if "swiotlb" in line:          # 幂等：已补过就跳过
                return line
            # 只在引号紧邻 ubiblock0_1 的 bootargs 字符串里插入，避免误伤分区名等
            return line.replace('ubiblock0_1"', 'ubiblock0_1' + ADD + '"')
        new = re.sub(r'[^\n]*ubiblock0_1[^\n]*', lambda m: fix(m.group(0)), t)
        if new != t:
            open(p, "w", encoding="utf-8").write(new)
            changed.append(os.path.relpath(p, root))
if changed:
    print("AX5-VPN: injected bootargs swiotlb/coherent_pool into:", changed)
else:
    print("AX5-VPN: WARNING no ubiblock0_1 bootargs line found in DTS - verify manually")
    sys.exit(0)
PY
fi

# 首轮 mtd18 实测（2026-12-01）：链路 UP 1G 但 ARP/DHCP/HTTP 全无。
# 因为没串口，无法证明是内核没起来还是 br-lan 挂空，所以这里不再靠猜网口名：
# 写一个首次启动自纠正脚本，按设备树 label / dp2..dp5 节点在运行时把真实网dev
# 名字填进 br-lan，同时把 LAN 固定成第二层路由目标地址 192.168.2.1/24。
UCIDEF="../target/linux/qualcommax/base-files/etc/uci-defaults/zz-ax5-lan"
if [ -d "../target/linux/qualcommax" ]; then
mkdir -p "$(dirname "$UCIDEF")"
cat > "$UCIDEF" <<'AX5LAN'
#!/bin/sh
# 名称无关的 LAN/WAN 绑定 + LAN=192.168.2.1/24。
# 返回非 0 时 uci-defaults 不会删除本脚本，下次开机再试（避免一次探测失败就固化错配置）。

lan=""
wan=""
for nd in /sys/class/net/*; do
	n=${nd##*/}
	case "$n" in
		lo|br-*|ifb*|tun*|sit*|wg*|dummy*) continue ;;
	esac
	[ -e "$nd/of_node" ] || continue
	lbl=""
	[ -f "$nd/of_node/label" ] && lbl=$(tr -d '\0' < "$nd/of_node/label")
	node=$(basename "$(readlink -f "$nd/of_node" 2>/dev/null)" 2>/dev/null)
	case "$lbl/$node/$n" in
		*wan*|*dp5*) wan=$n ;;
		lan*|*dp2*|*dp3*|*dp4*) lan="$lan $n" ;;
	esac
done

[ -n "$lan" ] || exit 1

# 找 br-lan 对应的 device 段
lsec=""
for s in $(uci -q show network | sed -n 's/^network\.\([A-Za-z0-9_-]*\)=device$/\1/p'); do
	[ "$(uci -q get network.$s.name)" = "br-lan" ] && lsec=$s
done
[ -n "$lsec" ] || lsec=lan

while uci -q del_list network.$lsec.ports >/dev/null 2>&1; do :; done
for p in $lan; do
	uci add_list network.$lsec.ports="$p"
done
[ -n "$wan" ] && uci -q set network.wan.device="$wan"

uci set network.lan.proto='static'
uci set network.lan.ipaddr='192.168.2.1'
uci set network.lan.netmask='255.255.255.0'
uci -q set network.lan.delegate='0'

uci -q set dhcp.lan.interface='lan'
uci -q set dhcp.lan.start='100'
uci -q set dhcp.lan.limit='100'
uci -q set dhcp.lan.leasetime='12h'

uci commit network
uci -q commit dhcp
exit 0
AX5LAN
chmod +x "$UCIDEF"
echo "AX5-VPN: installed $UCIDEF (runtime netdev detection + LAN 192.168.2.1/24)"
fi

# 第四段（run #7，2026-12-02）：给板级 DTB 补 /memory = 0x40000000 + 256MiB。
# 依据（本轮已离线核实，不再是猜测）：
#   - 上游 target/linux/qualcommax/dts/ipq6000-ax5.dts 只有 model/compatible，
#     它 include 的 ipq6000-xiaomi.dtsi 里也没有任何 device_type="memory" 节点，
#     所以编出来的 redmi,ax5 DTB 根本没有 /memory，只能指望 U-Boot 的
#     fdt_fixup_memory_banks 现场新建节点（transition 是「已有节点被改值」，
#     「没有节点时会不会新建」从未被证伪）。
#   - 真机内存 256MiB 由用户确认，且 transition 运行时 /memory = 0x40000000+0x10000000。
#   - CONFIG_MTD_UBI_BLOCK=y（上游 config-6.18 第 279 行）→ root=/dev/ubiblock0_1
#     这条已经排除，不用再怀疑根设备。
# 这是本轮唯一改动：不动 bootargs、不动网口、不动内存 profile 选项。
# 若 U-Boot 本来就会注入，这段等价无害；若不会，就是根因。
DTS_DIR="../target/linux/qualcommax/dts"
if [ -d "$DTS_DIR" ]; then
PYTHON=python3
command -v python3 >/dev/null 2>&1 || PYTHON=python
"$PYTHON" - "$DTS_DIR" <<'PY'
import os, re, sys
dts = sys.argv[1]
target = None
# 1) 先找真正的板级文件（含 "redmi,ax5" compatible）
for dirpath, _, files in os.walk(dts):
    for fn in files:
        if not fn.endswith((".dts", ".dtsi")):
            continue
        p = os.path.join(dirpath, fn)
        try:
            t = open(p, encoding="utf-8", errors="ignore").read()
        except Exception:
            continue
        if '"redmi,ax5"' in t:
            target = p
            break
    if target:
        break
if not target:
    print("AX5-VPN: WARNING 'redmi,ax5' compatible not found under", dts, "- skip /memory patch")
    sys.exit(0)
t = open(target, encoding="utf-8", errors="ignore").read()
if re.search(r'device_type\s*=\s*"memory"', t):
    print("AX5-VPN: %s already has a memory node; nothing to do" % os.path.basename(target))
    sys.exit(0)
ADD = (
    "\n/ {\n"
    "\tmemory@40000000 {\n"
    '\t\tdevice_type = "memory";\n'
    "\t\treg = <0x0 0x40000000 0x0 0x10000000>;   /* 256MiB, confirmed on real device */\n"
    "\t};\n"
    "};\n"
)
open(target, "w", encoding="utf-8").write(t.rstrip("\n") + "\n" + ADD)
print("AX5-VPN: injected /memory 0x40000000+256MiB into", os.path.relpath(target, dts))
PY
fi
