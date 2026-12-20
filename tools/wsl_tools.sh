set -e
mkdir -p ~/gba_build/debs ~/gba_build/local && cd ~/gba_build/debs
apt-get download bison flex libfl2 libfl-dev m4 cpio device-tree-compiler libfdt1 u-boot-tools libssl-dev libyaml-0-2 python3-dev libpython3-dev 2>&1 | tail -3 || true
for d in *.deb; do dpkg -x "$d" ../local; done
ls ../local/usr/bin | head -50
cd ~/gba_build
if [ ! -d gcc-arm ]; then
  curl -sL -o tc.tar.xz https://developer.arm.com/-/media/Files/downloads/gnu/13.3.rel1/binrel/arm-gnu-toolchain-13.3.rel1-x86_64-aarch64-none-linux-gnu.tar.xz
  mkdir gcc-arm && tar -xf tc.tar.xz -C gcc-arm --strip-components=1 && rm tc.tar.xz
fi
gcc-arm/bin/aarch64-none-linux-gnu-gcc --version | head -1
