# Build the ZynqMP PMU firmware for the gba_zu15 XSA (Vitis 2024.2 Python API).
#   vitis -s sw/vitis_pmufw.py <xsa> <workspace>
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
    name="pmu_plat", hw_design=xsa, os="standalone", cpu="psu_pmu_0",
    domain_name="pmu_dom", generate_dtb=False)
plat.build()
xpfm = glob.glob(os.path.join(ws, "pmu_plat", "export", "pmu_plat", "*.xpfm"))[0]
try:
    print("templates:", [t for t in client.get_template_names() if "pmu" in t.lower()])
except Exception as e:
    print("templates n/a", e)
app = client.create_app_component(name="pmufw", platform=xpfm, domain="pmu_dom", template="zynqmp_pmufw")
app.build()
hits = glob.glob(os.path.join(ws, "pmufw", "**", "*.elf"), recursive=True)
print("ELF", hits)
if hits:
    shutil.copy(hits[0], os.path.join(os.path.dirname(xsa), "pmufw.elf"))
    print("PMUFW_DONE", hits[0])
vitis.dispose()
