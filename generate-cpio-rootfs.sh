#!/bin/bash
#
# Usage: generate_cpio_rootfs.sh <tee os type> <platform_name>
#        generate_cpio_rootfs.sh <tee os type> <platform_name> clean
#        generate_cpio_rootfs.sh <tee os type> <platform_name> nocpio
#
# All credits to Linus Walleij that wrote this initially.

# exit as soon as an error is encoutered
set -e; [[ "${TRACE}" ]] && set -x

echo "Generator for a simple initramfs root filesystem for some ARM targets"

CURDIR="$(dirname "$(readlink -f "$0")")"

declare TBOX_INITTAB=etc/inittab-tbox
declare INIT_WRAPPER=${CURDIR}/init
if [[ "$1" == "none" ]]; then
    declare FILELIST=${CURDIR}/filelist-notee.txt
    declare VEXPRESS=etc/inittab-vexpress-notee
else
    declare FILELIST=${CURDIR}/filelist.txt
    declare VEXPRESS=etc/inittab-vexpress
fi

if [ ! -z ${ROOTFS_BUILDROOT} ];then
  cp ${FILELIST} ${ROOTFS_BUILDROOT}/filelist.txt
  cp -r ${CURDIR}/etc ${ROOTFS_BUILDROOT}/

  CURDIR="${ROOTFS_BUILDROOT}"
  cd ${CURDIR}
fi

STAGEDIR=${CURDIR}/stage
BUILDDIR=${CURDIR}/build
OUTFILE=${CURDIR}/rootfs-$2.cpio
BUSYBOXDIR="${BUSYBOX_PATH:-${CURDIR}/../busybox}"

if [ "$3" = "clean" -o "$3" = "distclean" ]; then
    echo "Cleaning"
    rm -rf ${STAGEDIR} ${BUILDDIR}
    rm -f ${OUTFILE} ${CURDIR}/etc/hostname ${CURDIR}/etc/inittab
    rm -f ${CURDIR}/filelist-tmp.txt ${CURDIR}/filelist-final.txt
    exit 0
fi

STRACEVER=strace-4.7
STRACE=${CURDIR}/${STRACEVER}

# Helper function to copy one level of files and then one level
# of links from a directory to another directory.
function clone_dir()
{
    SRCDIR=$1
    DSTDIR=$2
    FILES=`find ${SRCDIR} -maxdepth 1 -type f`
    for file in ${FILES} ; do
        BASE=`basename $file`
        cp $file ${DSTDIR}/${BASE}
        # ${STRIP} -s ${DSTDIR}/${BASE}
    done;

    # Clone links from the toolchain binary library dir
    LINKS=`find ${SRCDIR} -maxdepth 1 -type l`
    cd ${DSTDIR}
    for file in ${LINKS} ; do
        BASE=`basename $file`
        TARGET=`readlink $file`
        ln -sf ${TARGET} ${BASE}
    done;
    cd ${CURDIR}
}

CC_PREFIX=`${CROSS_COMPILE}gcc -dumpmachine`
case "${CC_PREFIX}" in
aarch64-linux-gnu | aarch64-none-linux-gnu | aarch64-elf)
    LIBCBASE=$(dirname $(${CROSS_COMPILE}gcc -print-file-name=ld-linux-aarch64.so.1))/..
    export ARCH=arm64
    ;;
arm-linux-gnueabihf)
    LIBCBASE=$(dirname $(${CROSS_COMPILE}gcc -print-file-name=ld-linux-armhf.so.3))/..
    export ARCH=arm
    ;;
*)
    echo "Unsupported arch"
    exit 1
    ;;
esac

function generate_inittab()
{
	# Expand variables ${...} taking value from the environment
	# http://superuser.com/a/302847
	cat $1 | awk '{while(match($0,"[$]{[^}]*}")) {var=substr($0,RSTART+2,RLENGTH -3);gsub("[$]{"var"}",ENVIRON[var])}}1'>$2
}

case $2 in
    "vexpress")
        CFLAGS=${CFLAGS-"-Wno-strict-aliasing -Wno-unused-result -marm -mabi=aapcs-linux -mthumb -mthumb-interwork -mcpu=cortex-a15"}
        cp ${VEXPRESS} etc/inittab
        echo "Vexpress" > etc/hostname
        ;;

    "fvp")
        echo "Building FVP root filesystem"
        cp ${VEXPRESS} etc/inittab
        cp ${TBOX_INITTAB} etc/inittab.tbox
        cp ${INIT_WRAPPER} init
        echo "FVP" > etc/hostname
        echo "tbox" > etc/hostname.tbox
        ;;

    "rpi3")
        echo "Building RPi3 root filesystem"
        cp etc/inittab-rpi3 etc/inittab
        echo "RPi3" > etc/hostname
        ;;

    "poplar")
        echo "Building Poplar root filesystem"
        cp etc/inittab-poplar etc/inittab
        echo "poplar" > etc/hostname
        ;;

    "hikey")
        echo "Building HiKey root filesystem"
        export CFG_NW_CONSOLE_UART=${CFG_NW_CONSOLE_UART:-3}
        generate_inittab etc/inittab-hikey etc/inittab
        echo "HiKey" > etc/hostname
        ;;

    "hikey960")
        echo "Building HiKey960 root filesystem"
        export CFG_CONSOLE_UART=${CFG_CONSOLE_UART:-6}
        generate_inittab etc/inittab-hikey960 etc/inittab
        echo "HiKey960" > etc/hostname
        ;;

    "mt8173-evb")
        cp etc/inittab-mt8173 etc/inittab
        echo "MT8173_EVB" > etc/hostname
        ;;

    "dra7xx")
        echo "Building DRA7xx root filesystem"
        cp etc/inittab-dra7xx etc/inittab
        echo "DRA7xx" > etc/hostname
        ;;

    "am43xx")
        echo "Building AM43xx root filesystem"
        cp etc/inittab-am43xx etc/inittab
        echo "AM43xx" > etc/hostname
        ;;

    *)
        echo "Usage: $0 [versatile|vexpress|fvp|rpi3|poplar|hikey|hikey960|mt8173-evb|dra7xx|am43xx]"
        exit 1
        ;;
esac

# Define more tools
STRIP=${CROSS_COMPILE}strip

echo "OUTFILE = ${OUTFILE}"

echo "Check prerequisites..."
echo -n "Check crosscompiler ... "
${CROSS_COMPILE}gcc --version > /dev/null ; if [ ! $? -eq 0 ] ; then
    echo "ERROR: cross-compiler ${CROSS_COMPILE}gcc cannot be run!"
    echo "ABORTING."
    exit 1
else
    echo "OK"
fi

echo -n "Check # of CPUs ..."
_NPROCESSORS_ONLN=`getconf _NPROCESSORS_ONLN`
echo $_NPROCESSORS_ONLN

if [ "$3" != "nocpio" ]; then
    echo -n "gen_init_cpio ... "
    if [ -z "$(which gen_init_cpio)" ] ; then
        echo "ERROR: gen_init_cpio not in PATH=$PATH"
        echo "Copy this binary from the Linux build tree."
        echo "Or set your PATH into the Linux kernel tree, I don't care..."
        echo "ABORTING."
        exit 1
    else
        echo "OK"
    fi
fi

# Clone the busybox git if we don't have it...
if [ ! -d ${BUSYBOXDIR} ] ; then
    echo "It appears we're missing a busybox git"
    echo "Failed. ABORTING."
    exit 1
fi

# Copy the template of static files to be used
cp filelist.txt filelist-tmp.txt

# A build for another compiler or busybox starts over: make would keep
# the other's objects and configuration, the stage its libraries.
BUILD_ID="${CROSS_COMPILE} busybox $(sed -n 's/^\(VERSION\|PATCHLEVEL\|SUBLEVEL\) = //p' ${BUSYBOXDIR}/Makefile | tr '\n' .)"
if [ "$(cat ${BUILDDIR}/.build-id 2>/dev/null)" != "${BUILD_ID}" ]; then
    rm -rf ${STAGEDIR} ${BUILDDIR}
    mkdir -p ${BUILDDIR}
    echo "${BUILD_ID}" > ${BUILDDIR}/.build-id
fi

# Prep dirs
mkdir -p ${STAGEDIR}
mkdir -p ${STAGEDIR}/lib
mkdir -p ${STAGEDIR}/sbin
mkdir -p ${BUILDDIR}
mkdir -p ${STAGEDIR}/etc/udhcp

# For using the git version
cd ${BUSYBOXDIR}
if [ ! -e ${BUILDDIR}/.config ]; then
  make O=${BUILDDIR} defconfig
  echo "Configuring cross compiler etc..."
  # Comment in this line to create a statically linked busybox
  #sed -i "s/^#.*CONFIG_STATIC.*/CONFIG_STATIC=y/" ${BUILDDIR}/.config
  sed -i -e "s|CONFIG_CROSS_COMPILER_PREFIX=\"\"|CONFIG_CROSS_COMPILER_PREFIX=\"${CROSS_COMPILE}\"|g" ${BUILDDIR}/.config
  sed -i -e "s/CONFIG_EXTRA_CFLAGS=\"\"/CONFIG_EXTRA_CFLAGS=\"${CFLAGS}\"/g" ${BUILDDIR}/.config
  sed -i -e "s/CONFIG_PREFIX=\".*\"/CONFIG_PREFIX=\"..\/stage\"/g" ${BUILDDIR}/.config
  # Turn off "eject" command, we don't have a CDROM
  sed -i -e "s/CONFIG_EJECT=y/\# CONFIG_EJECT is not set/g" ${BUILDDIR}/.config
  sed -i -e "s/CONFIG_FEATURE_EJECT_SCSI=y/\# CONFIG_FEATURE_EJECT_SCSI is not set/g" ${BUILDDIR}/.config
  #make O=${BUILDDIR} menuconfig
fi
make -j${_NPROCESSORS_ONLN} O=${BUILDDIR} V=${VERBOSE}
make O=${BUILDDIR} V=${VERBOSE} install

# copy udhcp simple script to the stage
cp ${BUSYBOXDIR}/examples/udhcp/simple.script ${STAGEDIR}/etc/udhcp/

cd ${CURDIR}

# First the flat library where arch-independent stuff will
# end up
clone_dir ${LIBCBASE}/lib ${STAGEDIR}/lib

# The C library may be in lib64, with only the dynamic loader in lib
# (Arm's GNU toolchain): it goes in /lib too, which /lib64 links to, as
# the loader looks in /lib64.
if [ -d ${LIBCBASE}/lib64 ] ; then
    clone_dir ${LIBCBASE}/lib64 ${STAGEDIR}/lib
    echo "slink /lib64 lib 755 0 0" >> filelist-tmp.txt
fi

# GCC's runtime libraries, which a GCC toolchain may keep outside the C
# library's directories (Arm's does): libstdc++'s link goes in (the file
# is the root file system's to add), libgcc_s and libatomic wholly.
for name in libgcc_s.so.1 libatomic.so.1 libstdc++.so.6 ; do
    [ -e ${STAGEDIR}/lib/${name} ] && continue
    file=`${CROSS_COMPILE}gcc -print-file-name=${name}`
    [ -e ${file} ] || continue
    cp `readlink -f ${file}` ${STAGEDIR}/lib/
    [ -L ${file} ] && ln -sf `readlink ${file}` ${STAGEDIR}/lib/${name}
done

# The C library may be in a per-arch subdir (multiarch)
# OR it may not...
if [ -d ${LIBCBASE}/lib/${CC_PREFIX} ] ; then
    mkdir -p ${STAGEDIR}/lib/${CC_PREFIX}
    echo "dir /lib/${CC_PREFIX} 755 0 0" >> filelist-tmp.txt
    clone_dir ${LIBCBASE}/lib/${CC_PREFIX} ${STAGEDIR}/lib/${CC_PREFIX}
fi

# Add files by searching stage directory
BINFILES=`find ${STAGEDIR}/bin -maxdepth 1 -type f`
for file in ${BINFILES} ; do
    BASE=`basename $file`
    echo "file /bin/${BASE} $file 755 0 0" >> filelist-tmp.txt
done;

SBINFILES=`find ${STAGEDIR}/sbin -maxdepth 1 -type f`
for file in ${SBINFILES} ; do
    BASE=`basename $file`
    echo "file /sbin/${BASE} $file 755 0 0" >> filelist-tmp.txt
done;

LIBFILES=`find ${STAGEDIR}/lib -maxdepth 1 -type f -a -not -name "*.a" \
	-a -not -name "libstdc++*" -a -not -name "libasan*" \
	-a -not -name "libubsan*" -a -not -name "libgfortran*" \
	-a -not -name "libnss_nis*" -a -not -name "liblsan*" \
	-a -not -name "libtsan*" -a -not -name "libitm*"`
for file in ${LIBFILES} ; do
    BASE=`basename $file`
    echo "file /lib/${BASE} $file 755 0 0" >> filelist-tmp.txt
done;

LIBLINKS=`find ${STAGEDIR}/lib -maxdepth 1 -type l`
for file in ${LIBLINKS} ; do
    BASE=`basename $file`
    TARGET=`readlink $file`
    echo "slink /lib/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
done;

# Add multiarch libarary dir
if [ -d ${STAGEDIR}/lib/${CC_PREFIX} ] ; then
    echo "dir /lib/${CC_PREFIX} 755 0 0" >> filelist-tmp.txt
    CLIBFILES=`find ${STAGEDIR}/lib/${CC_PREFIX} -maxdepth 1 -type f`
    for file in ${CLIBFILES} ; do
        BASE=`basename $file`
        echo "file /lib/${CC_PREFIX}/${BASE} $file 755 0 0" >> filelist-tmp.txt
    done;
    CLIBLINKS=`find ${STAGEDIR}/lib/${CC_PREFIX} -maxdepth 1 -type l`
    for file in ${CLIBLINKS} ; do
        BASE=`basename $file`
        TARGET=`readlink $file`
        echo "slink /lib/${CC_PREFIX}/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
    done;
fi

# Add links by searching stage directory
LINKSBIN=`find ${STAGEDIR}/bin -maxdepth 1 -type l`
for file in ${LINKSBIN} ; do
    BASE=`basename $file`
    TARGET=`readlink $file`
    echo "slink /bin/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
done;

LINKSSBIN=`find ${STAGEDIR}/sbin -maxdepth 1 -type l`
for file in ${LINKSSBIN} ; do
    BASE=`basename $file`
    TARGET=`readlink $file`
    echo "slink /sbin/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
done;

LINKSUSRBIN=`find ${STAGEDIR}/usr/bin -maxdepth 1 -type l`
for file in ${LINKSUSRBIN} ; do
    BASE=`basename $file`
    TARGET=`readlink $file`
    echo "slink /usr/bin/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
done;

LINKSUSRSBIN=`find ${STAGEDIR}/usr/sbin -maxdepth 1 -type l`
for file in ${LINKSUSRSBIN} ; do
    BASE=`basename $file`
    TARGET=`readlink $file`
    echo "slink /sbin/${BASE} ${TARGET} 755 0 0" >> filelist-tmp.txt
done;

diff filelist-final.txt filelist-tmp.txt >/dev/null 2>&1 || mv filelist-tmp.txt filelist-final.txt

if [ "$3" != "nocpio" ]; then
    gen_init_cpio filelist-final.txt > ${OUTFILE}
    if [ -f ${OUTFILE} ] ; then
        echo "New rootfs ready in ${OUTFILE}"
    fi
fi

