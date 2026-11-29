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
