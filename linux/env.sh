# source me inside WSL: environment for the gba_zu15 Linux build (no root needed)
export GB=~/gba_build
export PATH=$GB/local/usr/bin:$GB/gcc-arm/bin:$PATH
export LD_LIBRARY_PATH=$GB/local/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH}
export M4=$GB/local/usr/bin/m4
export BISON_PKGDATADIR=$GB/local/usr/share/bison
export ARCH=arm64
export CROSS_COMPILE=aarch64-none-linux-gnu-
export REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
