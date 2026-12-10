# Source this file to use the pinned toolchain: `. tools/env.sh`
# It puts the pinned V first on PATH and points V at the pinned veyfert through VFLAGS.
_atreus_root=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)
_atreus_tc=${ATREUS_TOOLCHAIN:-$_atreus_root/.toolchain}
export PATH="$_atreus_tc/v:$PATH"
export VFLAGS="-path @vlib|@vmodules|$_atreus_tc/vlibs${VFLAGS_EXTRA:+ $VFLAGS_EXTRA}"
export ATREUS_RESVG="$_atreus_tc/resvg"
export TSAN_OPTIONS="suppressions=$_atreus_tc/vlibs/veyfert/tests/tsan.supp"
unset _atreus_root _atreus_tc
