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

#修复启动参数：AX5 (IPQ6018, 256MB RAM) 的内核 cmdline 必须带
#  swiotlb=1 coherent_pool=2M
#否则 ath11k / NSS 在早期 DMA 初始化阶段卡死——现象就是状态灯频闪、进不去系统。
#实证：能启动的 transition_ax5.ubi 其 chosen 串为
#  root=/dev/ubiblock0_1 swiotlb=1 coherent_pool=2M
#而失败镜像里只有  root=/dev/ubiblock0_1 （缺这两个参数）。
#源码 target/linux/qualcommax/dts/ipq6000-xiaomi.dtsi 里是
#  bootargs-append = " root=/dev/ubiblock0_1";
#这里在编译前把它补成与已知可启动镜像完全一致（只补这两个参数，不加其它变量）。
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
