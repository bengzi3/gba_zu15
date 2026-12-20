# Build PMU firmware + FSBL for the gba_zu15 XSA with the Vitis 2024.2 Python API.
#   vitis -s sw/vitis_boot.py <xsa> <workspace>
import sys, os, shutil, glob
import vitis

xsa = os.path.abspath(sys.argv[1])
ws = os.path.abspath(sys.argv[2])
if os.path.isdir(ws):
    shutil.rmtree(ws)
os.makedirs(ws)

client = vitis.create_client()
client.set_workspace(path=ws)
plat = client.create_platform_component(
    name="gba_plat", hw_design=xsa, os="standalone", cpu="psu_cortexa53_0",
    domain_name="standalone_a53")
plat.build()

found = {}
for name in ("fsbl.elf", "pmufw.elf"):
    hits = glob.glob(os.path.join(ws, "**", name), recursive=True)
    print(name, hits)
    if hits:
        found[name] = hits[0]
out = os.path.join(os.path.dirname(xsa))
for name, path in found.items():
    shutil.copy(path, os.path.join(out, name))
print("BOOT_ELF_DONE", found)
vitis.dispose()
