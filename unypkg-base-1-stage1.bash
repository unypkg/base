#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2154

## This is the unypkg base system build script - stage 1
## Created by Micha Cassola mich@casso.la
######################################################################################################################
######################################################################################################################
# Run as root on Ubuntu LTS

cat <<EOF


######################################################################################################################
######################################################################################################################

Stage 1 - Setting up the build system

######################################################################################################################
######################################################################################################################


EOF

if [[ $EUID -gt 0 ]]; then
    echo "Not root, exiting..."
    exit
fi

### Getting Variables from files / environment
[[ -f UNY_AUTO_PAT ]] && UNY_AUTO_PAT="$(cat UNY_AUTO_PAT)"
export UNY_AUTO_PAT
[[ -f GH_TOKEN ]] && GH_TOKEN="$(cat GH_TOKEN)"
export GH_TOKEN

export UNY_TEST_MODE="${UNY_TEST_MODE:-yes}"
export UNY_TEST_REPO="${UNY_TEST_REPO:-unypkg/base-test}"
export UNY_CREATE_REPOS="${UNY_CREATE_REPOS:-no}"
export UNY_CHECK_NEWER="${UNY_CHECK_NEWER:-no}"
export UNY_ARCHIVE_FORMAT="${UNY_ARCHIVE_FORMAT:-zst}"
export UNY_RUN_TESTS="${UNY_RUN_TESTS:-no}"
export UNY_PUBLISH_RELEASE="${UNY_PUBLISH_RELEASE:-yes}"
export UNY_UNYPKG_REF="${UNY_UNYPKG_REF:-test}"
export UNY_TOOLCHAIN_SOURCE="${UNY_TOOLCHAIN_SOURCE:-stable-lfs}"

apt update && apt install -y gcc g++ gperf bison flex texinfo help2man make libncurses5-dev \
    python3-dev autoconf automake libtool libtool-bin gawk curl bzip2 xz-utils unzip zstd \
    patch libstdc++6 rsync gh git meson ninja-build gettext autopoint libsigsegv-dev pkgconf patchelf

######################################################################################################################
######################################################################################################################
### Installing the unypkg script (from local checkout or v2-test branch, never production uny.nu/pkg)
mkdir -p /uny/pkg/unypkg /uny/etc /uny/build /uny/ver /uny/tmp /uny/dev /uny/proc /uny/sys /uny/run /uny/git
mkdir -p /uny/uny/paths /uny/uny/root /uny/usr/bin
ln -sfn /uny/etc /etc/uny
for dir in pkg git etc build ver; do
    ln -sfn "/$dir" "/uny/uny/$dir"
done
ln -sfn /nux /uny/uny/nux

if [[ -n "${UNY_UNYPKG_DIR:-}" && -d "$UNY_UNYPKG_DIR" ]]; then
    cp -a "$UNY_UNYPKG_DIR"/* /uny/pkg/unypkg/
    chmod +x /uny/pkg/unypkg/bin/unyp /uny/pkg/unypkg/bin/unyc
    ln -sf /uny/pkg/unypkg/bin/unyp /bin/unyp
    ln -sf /uny/pkg/unypkg/bin/unyc /bin/unyc
    mkdir -p /uny/git/unypkg
    ln -sf /uny/pkg/unypkg/fn /uny/git/unypkg/fn
else
    UNY_ALLOW_REINSTALL=yes UNY_V2=yes wget -qO- "https://raw.githubusercontent.com/unypkg/unypkg/refs/heads/${UNY_UNYPKG_REF}/inst" | sh
fi

mkdir -p /uny/git/tree/tend
if [[ -n "${UNY_TREE_DIR:-}" && -f "$UNY_TREE_DIR/tend/pollinate.sh" ]]; then
    cp -a "$UNY_TREE_DIR/tend/pollinate.sh" /uny/git/tree/tend/pollinate.sh
else
    wget -qO /uny/git/tree/tend/pollinate.sh "https://raw.githubusercontent.com/unypkg/tree/refs/heads/${UNY_TREE_REF:-main}/tend/pollinate.sh"
fi

### unypkg functions
source /uny/git/unypkg/fn
source /uny/git/tree/tend/pollinate.sh

# Prevent 15-minute wget read stalls and route ftp.gnu.org through ftpmirror.gnu.org
wget() {
    local -a args=()
    local arg
    for arg in "$@"; do
        if [[ "$arg" == https://ftp.gnu.org/gnu/* ]]; then
            args+=("${arg/https:\/\/ftp.gnu.org\/gnu\//https:\/\/ftpmirror.gnu.org\/gnu\/}")
        else
            args+=("$arg")
        fi
    done
    command wget --prefer-family=IPv4 --connect-timeout=15 --read-timeout=30 --tries=5 --retry-connrefused "${args[@]}" ||
        command wget --prefer-family=IPv4 --connect-timeout=15 --read-timeout=30 --tries=3 "$@" || {
        echo "ERROR: wget failed for: $*" >&2
        exit 1
    }
}

curl() {
    command curl -4 --connect-timeout 15 --speed-time 30 --speed-limit 1024 --retry 4 --retry-delay 2 "$@"
}

uny_build_date
uny_auto_github_conf

set -xv

### Setup the Shell
ln -fs /bin/bash /bin/sh

export UNY=/uny
tee >/root/.bash_profile <<EOF
export UNY=/uny
PS1='\u:\w\$ '
#if [ -n "$BASH_VERSION" ]; then
    # include .bashrc if it exists
    #if [ -f "$HOME/.bashrc" ]; then
    #    . "$HOME/.bashrc"
    #fi
#fi
EOF
[ ! -e /etc/bash.bashrc ] || mv -v /etc/bash.bashrc /etc/bash.bashrc.NOUSE
# shellcheck source=/dev/null
source /root/.bash_profile

### Add uny user
groupadd uny
useradd -s /bin/bash -g uny -m -k /dev/null uny

### Create uny chroot skeleton
mkdir -pv "$UNY"/home
mkdir -pv "$UNY"/sources/unygit
chmod -v a+wt "$UNY"/sources

mkdir -pv "$UNY"/{etc,var} "$UNY"/usr/{bin,lib,sbin}
mkdir -pv "$UNY"/uny/build/logs

for i in bin lib sbin; do
    ln -sv usr/$i "$UNY"/$i
done

case $(uname -m) in
x86_64) mkdir -pv "$UNY"/lib64 ;;
esac

mkdir -pv "$UNY"/tools

chown -R uny:uny "$UNY"/* #{usr{,/*},lib,var,etc,bin,sbin,tools}
case $(uname -m) in
x86_64) chown -v uny "$UNY"/lib64 ;;
esac

######################################################################################################################
### Download sources (reuse pre-collected $UNY/sources if present, else run unypkg-base-0-sources.bash)
if compgen -G "$UNY/sources/*.tar.*" >/dev/null 2>&1; then
    echo "Using pre-collected sources in $UNY/sources"
else
    chmod +x "$(dirname "$0")/unypkg-base-0-sources.bash"
    "$(dirname "$0")/unypkg-base-0-sources.bash" || exit 1
fi

######################################################################################################################
### Run the next part as uny user

cat <<EOF


######################################################################################################################
######################################################################################################################

Building temporary system as uny user

######################################################################################################################
######################################################################################################################


EOF

# Change ownership to uny
chown -R uny:uny "$UNY"/*

sudo -i -u uny bash <<"EOFUNY" || exit 1
set -evx

######################################################################################################################
######################################################################################################################
### Functions

source /uny/git/unypkg/fn
source /uny/git/tree/tend/pollinate.sh

######################################################################################################################
######################################################################################################################

cat >~/.bash_profile <<"EOF"
exec env -i HOME=$HOME TERM=$TERM PS1='\u:\w\$ ' /bin/bash
EOF

cat >~/.bashrc <<"EOF"
set +h
umask 022
UNY=/uny
LC_ALL=POSIX
UNY_TGT=$(uname -m)-uny-linux-gnu
PATH=/usr/bin
if [ ! -L /bin ]; then PATH=/bin:$PATH; fi
PATH=$UNY/tools/bin:$PATH
CONFIG_SITE=$UNY/usr/share/config.site
export UNY LC_ALL UNY_TGT PATH CONFIG_SITE
MAKEFLAGS="-j$(nproc)"
source /uny/git/unypkg/fn
source /uny/git/tree/tend/pollinate.sh
EOF
EOFUNY

sudo -i -u uny bash <<"EOFUNY" || exit 1
set -evx
source ~/.bashrc

######################################################################################################################
######################################################################################################################
### Start timing
SECONDS=0

######################################################################################################################
### Binutils Pass 1

pkgname="binutils"

unpack_cd

mkdir -v build
cd build || exit

../configure --prefix="$UNY"/tools \
    --with-sysroot="$UNY" \
    --target="$UNY_TGT" \
    --disable-nls \
    --enable-gprofng=no \
    --disable-werror \
    --enable-default-hash-style=gnu

make -j"$(nproc)"
make install

cleanup

######################################################################################################################
### GCC Pass 1

pkgname="gcc"

unpack_cd

### Additional packages
tar --auto-compress -xf ../mpfr-*.tar.*
mv -v mpfr-* mpfr
tar --auto-compress -xf ../gmp-*.tar.*
mv -v gmp-* gmp
tar --auto-compress -xf ../mpc-*.tar.*
mv -v mpc-* mpc

case $(uname -m) in
x86_64)
    sed -e '/m64=/s/lib64/lib/' \
        -i.orig gcc/config/i386/t-linux64
    ;;
esac

mkdir -v build
cd build || exit

glibcver="$(echo "$UNY"/sources/glibc-*.tar* | grep -Eo '[0-9]\.[0-9]+')"

../configure \
    --target="$UNY_TGT" \
    --prefix="$UNY"/tools \
    --with-glibc-version="$glibcver" \
    --with-sysroot="$UNY" \
    --with-newlib \
    --without-headers \
    --enable-default-pie \
    --enable-default-ssp \
    --disable-nls \
    --disable-shared \
    --disable-multilib \
    --disable-threads \
    --disable-libatomic \
    --disable-libgomp \
    --disable-libquadmath \
    --disable-libssp \
    --disable-libvtv \
    --disable-libstdcxx \
    --enable-languages=c,c++

make -j"$(nproc)"
make install

cd ..
cat gcc/limitx.h gcc/glimits.h gcc/limity.h > \
    "$(dirname "$("$UNY_TGT"-gcc -print-libgcc-file-name)")"/include/limits.h

cleanup

######################################################################################################################
### Linux API Headers

pkgname="linux"

unpack_cd

make mrproper
make headers
find usr/include -type f ! -name '*.h' -delete
cp -rv usr/include "$UNY"/usr

cleanup

######################################################################################################################
### glibc

pkgname="glibc"

case $(uname -m) in
i?86)
    ln -sfv ld-linux.so.2 "$UNY"/lib/ld-lsb.so.3
    ;;
x86_64)
    ln -sfv ../lib/ld-linux-x86-64.so.2 "$UNY"/lib64
    ln -sfv ../lib/ld-linux-x86-64.so.2 "$UNY"/lib64/ld-lsb-x86-64.so.3
    ;;
esac

unpack_cd

mkdir -v build
cd build || exit

echo "rootsbindir=/usr/sbin" >configparms

../configure \
    --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(../scripts/config.guess)" \
    --enable-kernel=5.15 \
    --with-headers="$UNY"/usr/include \
    --disable-nscd \
    libc_cv_slibdir=/usr/lib

make -j"$(nproc)"
make DESTDIR="$UNY" install

sed '/RTLDLIST=/s@/usr@@g' -i "$UNY"/usr/bin/ldd

#mkheaders_command=("$UNY"/tools/libexec/gcc/"$UNY_TGT"/*/install-tools/mkheaders)
"${mkheaders_command[@]}"

cleanup

######################################################################################################################
### Libstdc++

pkgname="gcc"

unpack_cd

mkdir -v build
cd build || exit

gccver="$(echo /uny/sources/gcc-* | grep -Eo "[0-9]+(\.[0-9]+)*" | sort -u)"

../libstdc++-v3/configure \
    --host="$UNY_TGT" \
    --build="$(../config.guess)" \
    CXX="$UNY_TGT-gcc" \
    --prefix=/usr \
    --disable-multilib \
    --disable-nls \
    --disable-libstdcxx-pch \
    --with-gxx-include-dir=/tools/"$UNY_TGT"/include/c++/"$gccver"

make -j"$(nproc)"
make DESTDIR="$UNY" install

rm -fv "$UNY"/usr/lib/lib{stdc++,stdc++fs,supc++}.la

cleanup

######################################################################################################################
### M4

pkgname="m4"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR="$UNY" install

cleanup

######################################################################################################################
### Ncurses

pkgname="ncurses"

unpack_cd

sed -i s/mawk// configure

mkdir build
pushd build || exit
../configure
make -C include
make -C progs tic
popd || exit

./configure \
    --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(./config.guess)" \
    --mandir=/usr/share/man \
    --with-manpage-format=normal \
    --with-shared \
    --without-normal \
    --with-cxx-shared \
    --without-debug \
    --without-ada \
    --disable-stripping \
    --enable-widec

make -j"$(nproc)"
make DESTDIR="$UNY" TIC_PATH="$(pwd)"/build/progs/tic install

echo "INPUT(-lncursesw)" >"$UNY"/usr/lib/libncurses.so

cleanup

######################################################################################################################
### Bash

pkgname="bash"

unpack_cd

./configure --prefix=/usr \
    --build="$(sh support/config.guess)" \
    --host="$UNY_TGT" \
    --without-bash-malloc

make -j"$(nproc)"
make DESTDIR=$UNY install

ln -sv bash $UNY/bin/sh

cleanup

######################################################################################################################
### Coreutils

pkgname="coreutils"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)" \
    --enable-install-program=hostname \
    --enable-no-install-program=kill,uptime

make -j"$(nproc)"
make DESTDIR=$UNY install

mv -v $UNY/usr/bin/chroot $UNY/usr/sbin
mkdir -pv $UNY/usr/share/man/man8
mv -v $UNY/usr/share/man/man1/chroot.1 $UNY/usr/share/man/man8/chroot.8
sed -i 's/"1"/"8"/' $UNY/usr/share/man/man8/chroot.8

cleanup

######################################################################################################################
### Diffutils

pkgname="diffutils"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    gl_cv_func_strcasecmp_works=yes \
    --build="$(./build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### File

pkgname="file"

unpack_cd

mkdir build
pushd build || exit

../configure --disable-bzlib \
    --disable-libseccomp \
    --disable-xzlib \
    --disable-zlib

make -j"$(nproc)"
popd || exit

./configure --prefix=/usr --host="$UNY_TGT" --build="$(./config.guess)"

make FILE_COMPILE="$(pwd)"/build/src/file -j"$(nproc)"
make DESTDIR=$UNY install

rm -v $UNY/usr/lib/libmagic.la

cleanup

######################################################################################################################
### Findutils

pkgname="findutils"

unpack_cd

./configure --prefix=/usr \
    --localstatedir=/var/lib/locate \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Gawk

pkgname="gawk"

unpack_cd

sed -i 's/extras//' Makefile.in

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Grep

pkgname="grep"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    gl_cv_func_strcasecmp_works=yes \
    --build="$(./build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Gzip

pkgname="gzip"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Make

pkgname="make"

unpack_cd

#sed -e '/ifdef SIGPIPE/,+2 d' \
#    -e '/undef  FATAL_SIG/i FATAL_SIG (SIGPIPE);' \
#    -i src/main.c

./configure --prefix=/usr \
    --without-guile \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Patch

pkgname="patch"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Sed

pkgname="sed"

unpack_cd

./configure --prefix=/usr   \
    --host=$UNY_TGT \
    --build=$(./build-aux/config.guess)

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Tar

pkgname="tar"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)"

make -j"$(nproc)"
make DESTDIR=$UNY install

cleanup

######################################################################################################################
### Xz

pkgname="xz"

unpack_cd

./configure --prefix=/usr \
    --host="$UNY_TGT" \
    --build="$(build-aux/config.guess)" \
    --disable-static \
    --docdir=/usr/share/doc/xz

make -j"$(nproc)"
make DESTDIR=$UNY install

rm -v $UNY/usr/lib/liblzma.la

cleanup

######################################################################################################################
### Zstd

pkgname="zstd"

unpack_cd

make CC="$UNY_TGT-gcc" HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0 prefix=/usr -j"$(nproc)"
make HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0 prefix=/usr DESTDIR="$UNY" install

cleanup

######################################################################################################################
### Binutils Pass 2

pkgname="binutils"

unpack_cd

sed '6031s/$add_dir//' -i ltmain.sh

mkdir -v build
cd build || exit

../configure \
    --prefix=/usr \
    --build="$(../config.guess)" \
    --host="$UNY_TGT" \
    --disable-nls \
    --enable-shared \
    --enable-gprofng=no \
    --disable-werror \
    --enable-64-bit-bfd \
    --enable-new-dtags \
    --enable-default-hash-style=gnu

make -j"$(nproc)"
make DESTDIR=$UNY install

rm -fv "$UNY"/usr/lib/lib{bfd,ctf,ctf-nobfd,opcodes,sframe}.{a,la}

cleanup

######################################################################################################################
### GCC Pass 2

pkgname="gcc"

unpack_cd

### Additional packages
tar --auto-compress -xf ../mpfr-*.tar.*
mv -v mpfr-* mpfr
tar --auto-compress -xf ../gmp-*.tar.*
mv -v gmp-* gmp
tar --auto-compress -xf ../mpc-*.tar.*
mv -v mpc-* mpc

case $(uname -m) in
x86_64)
    sed -e '/m64=/s/lib64/lib/' -i.orig gcc/config/i386/t-linux64
    ;;
esac

mkdir -v build
cd build || exit

../configure \
    --build="$(../config.guess)" \
    --host="$UNY_TGT" \
    --target="$UNY_TGT" \
    --prefix=/usr \
    --with-build-sysroot=$UNY \
    --enable-default-pie \
    --enable-default-ssp \
    --disable-fixincludes \
    --disable-nls \
    --disable-multilib \
    --disable-libatomic \
    --disable-libgomp \
    --disable-libquadmath \
    --disable-libsanitizer \
    --disable-libssp \
    --disable-libvtv \
    --enable-languages=c,c++ \
    CXX_FOR_TARGET="$UNY_TGT-gcc -nostdinc++" \
    LDFLAGS_FOR_TARGET=-L"$PWD"/"$UNY_TGT"/libgcc \
    target_configargs=gcc_cv_target_thread_file=posix

make -j"$(nproc)"
make DESTDIR=$UNY install

ln -sv gcc $UNY/usr/bin/cc

cleanup

set +vx

######################################################################################################################
######################################################################################################################
### Timing end
duration=$SECONDS
echo "$((duration / 60)) minutes and $((duration % 60)) seconds elapsed."
EOFUNY

######################################################################################################################
######################################################################################################################
### Run as root

cat <<EOF


######################################################################################################################
######################################################################################################################

Setting up the chroot system and building temporary tools inside of it

######################################################################################################################
######################################################################################################################


EOF

chown -R root:root $UNY/*
case $(uname -m) in
x86_64) chown -R root:root $UNY/lib64 ;;
esac

######################################################################################################################
######################################################################################################################
### Enter Chroot

unyc <<'EOFUNY2' || exit 1
set -evx
######################################################################################################################
######################################################################################################################
### In the Chroot

######################################################################################################################
### Chroot setup

mkdir -pv /home
mkdir -pv /etc/{opt,sysconfig}
mkdir -pv /lib/firmware

mkdir -pv /usr/{,local/}{include,src}
mkdir -pv /usr/local/{bin,lib,sbin}
mkdir -pv /usr/{,local/}share/{color,dict,doc,info,locale,man}
mkdir -pv /usr/{,local/}share/{misc,terminfo,zoneinfo}
mkdir -pv /usr/{,local/}share/man/man{1..8}
mkdir -pv /var/{cache,local,log,mail,opt,spool}
mkdir -pv /var/lib/{color,misc,locate}

ln -sfv /run /var/run
ln -sfv /run/lock /var/lock

install -dv -m 0750 /uny/root
install -dv -m 1777 /tmp /var/tmp

ln -sv /proc/self/mounts /etc/mtab
cat >/etc/hosts <<EOF
127.0.0.1  localhost $(hostname)
::1        localhost
EOF

cat >/etc/passwd <<"EOF"
root:x:0:0:root:/uny/root:/bin/bash
bin:x:1:1:bin:/dev/null:/usr/bin/false
daemon:x:6:6:Daemon User:/dev/null:/usr/bin/false
messagebus:x:18:18:D-Bus Message Daemon User:/run/dbus:/usr/bin/false
uuidd:x:80:80:UUID Generation Daemon User:/dev/null:/usr/bin/false
nobody:x:65534:65534:Unprivileged User:/dev/null:/usr/bin/false
EOF

cat >/etc/group <<"EOF"
root:x:0:
bin:x:1:daemon
sys:x:2:
kmem:x:3:
tape:x:4:
tty:x:5:
daemon:x:6:
floppy:x:7:
disk:x:8:
lp:x:9:
dialout:x:10:
audio:x:11:
video:x:12:
utmp:x:13:
usb:x:14:
cdrom:x:15:
adm:x:16:
messagebus:x:18:
input:x:24:
mail:x:34:
kvm:x:61:
uuidd:x:80:
wheel:x:97:
users:x:999:
nogroup:x:65534:
EOF

echo "tester:x:101:101::/home/tester:/bin/bash" >>/etc/passwd
echo "tester:x:101:" >>/etc/group
install -o tester -d /home/tester

##########################
#exec /usr/bin/bash --login
/usr/bin/bash --login
set -vx

touch /var/log/{btmp,lastlog,faillog,wtmp}
chgrp -v utmp /var/log/lastlog
chmod -v 664 /var/log/lastlog
chmod -v 600 /var/log/btmp

######################################################################################################################
######################################################################################################################
### Building temporary tools

######################################################################################################################
### Functions

# shellcheck source=/dev/null
source /uny/git/unypkg/fn
# shellcheck source=/dev/null
source /uny/git/tree/tend/pollinate.sh

######################################################################################################################
### Gettext

pkgname="gettext"

unpack_cd

./configure --disable-shared

make -j"$(nproc)"

cp -v gettext-tools/src/{msgfmt,msgmerge,xgettext} /usr/bin

cleanup

######################################################################################################################
### Bison

pkgname="bison"

unpack_cd

./configure --prefix=/usr \
    --docdir=/usr/share/doc/bison

make -j"$(nproc)"
make install

cleanup

######################################################################################################################
### Flex

pkgname="flex"

unpack_cd

./configure --prefix=/usr \
    --disable-static

make -j"$(nproc)"
make install

ln -svf flex /usr/bin/lex

cleanup

######################################################################################################################
### Perl

pkgname="perl"

unpack_cd

sh Configure -des \
    -Dprefix=/usr \
    -Dvendorprefix=/usr \
    -Duseshrplib \
    -Dprivlib=/usr/lib/perl5/core_perl \
    -Darchlib=/usr/lib/perl5/core_perl \
    -Dsitelib=/usr/lib/perl5/site_perl \
    -Dsitearch=/usr/lib/perl5/site_perl \
    -Dvendorlib=/usr/lib/perl5/vendor_perl \
    -Dvendorarch=/usr/lib/perl5/vendor_perl

make -j"$(nproc)"
make install

cleanup

######################################################################################################################
### Python

pkgname="python"

unpack_cd

./configure --prefix=/usr \
    --enable-shared \
    --without-ensurepip \
    --without-static-libpython

make -j"$(nproc)"
make install

cleanup

######################################################################################################################
### Texinfo

pkgname="texinfo"

unpack_cd

./configure --prefix=/usr

make -j"$(nproc)"
make install

cleanup

######################################################################################################################
######################################################################################################################
### Cleaning

rm -rf /usr/share/{info,man,doc}/*
find /usr/{lib,libexec} -name \*.la -delete
rm -rf /tools

######################################################################################################################
######################################################################################################################
### Timing end
duration=$SECONDS
echo "$((duration / 60)) minutes and $((duration % 60)) seconds elapsed."
EOFUNY2

######################################################################################################################
######################################################################################################################
### Package Stage 1 (isolated test artifact / sandbox release, never touching unypkg/stage1)

cd $UNY || exit 1
if [[ "${UNY_SEPARATE_SOURCES:-no}" == "yes" ]]; then
    echo "Removing /uny/sources from stage1 archive (UNY_SEPARATE_SOURCES=yes)"
    rm -rf "$UNY"/sources/*
fi
mkdir -p "${UNY_ARTIFACT_DIR:-/tmp/uny-artifacts}"
if [[ "${UNY_ARCHIVE_FORMAT:-zst}" == "zst" ]]; then
    stage1_archive="${UNY_ARTIFACT_DIR:-/tmp/uny-artifacts}/stage1-test-${uny_build_date_now}.tar.zst"
    tar --zstd -cpf "$stage1_archive" .
else
    stage1_archive="${UNY_ARTIFACT_DIR:-/tmp/uny-artifacts}/stage1-test-${uny_build_date_now}.tar.xz"
    XZ_OPT="-0 --threads=0" tar -cJpf "$stage1_archive" .
fi

if [[ "${UNY_TEST_MODE:-yes}" == "yes" ]]; then
    if [[ "${UNY_PUBLISH_RELEASE:-yes}" == "yes" && -n "${GH_TOKEN:-}" ]]; then
        uny_ensure_test_repo "$UNY_TEST_REPO"
        gh -R "$UNY_TEST_REPO" release create "stage1-test-${uny_build_date_now}" --prerelease --generate-notes "$stage1_archive"
    fi
else
    gh -R unypkg/stage1 release create stage1-"$uny_build_date_now" --generate-notes "$stage1_archive"
fi
