#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2154

## This is the unypkg base system build script - stage 2
## Created by michacassola mich@casso.la
######################################################################################################################
######################################################################################################################
# Run as root on Ubuntu LTS

cat <<EOF


######################################################################################################################
######################################################################################################################

Stage 2 - Building the final system in the /uny chroot

######################################################################################################################
######################################################################################################################


EOF

if [[ $EUID -gt 0 ]]; then
    echo "Not root, exiting..."
    exit 1
fi

apt update && apt install -y gh git zstd patchelf

### Getting Variables from files / environment
[[ -f UNY_AUTO_PAT ]] && UNY_AUTO_PAT="$(cat UNY_AUTO_PAT)"
export UNY_AUTO_PAT
# shellcheck disable=SC2034
[[ -f GH_TOKEN ]] && GH_TOKEN="$(cat GH_TOKEN)"
export GH_TOKEN

export UNY_TEST_MODE="${UNY_TEST_MODE:-yes}"
export UNY_TEST_REPO="${UNY_TEST_REPO:-unypkg/base-test}"
export UNY_ARCHIVE_FORMAT="${UNY_ARCHIVE_FORMAT:-zst}"
export UNY_RUN_TESTS="${UNY_RUN_TESTS:-no}"
export UNY_PUBLISH_RELEASE="${UNY_PUBLISH_RELEASE:-yes}"
export UNY_UNYPKG_REF="${UNY_UNYPKG_REF:-test}"

set -xv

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

### unypkg functions
source /uny/git/unypkg/fn

uny_build_date
uny_auto_github_conf

### Setup the Shell
ln -fs /bin/bash /bin/sh

export UNY=/uny
tee >/root/.bash_profile <<EOF
export UNY=/uny
PS1='\u:\w\$ '
EOF
[ ! -e /etc/bash.bashrc ] || mv -v /etc/bash.bashrc /etc/bash.bashrc.NOUSE
# shellcheck source=/dev/null
source /root/.bash_profile

# Cleaning GitHub runner
rm -rf /usr/local/lib/android
rm -rf /usr/share/dotnet
rm -rf /var/lib/docker
df -h

######################################################################################################################
######################################################################################################################
### Download / Extract Stage 1

mkdir -pv "$UNY"
cd "$UNY" || exit 1

if [[ -n "${UNY_STAGE1_ARCHIVE:-}" && -f "$UNY_STAGE1_ARCHIVE" ]]; then
    echo "Extracting provided Stage 1 archive: $UNY_STAGE1_ARCHIVE"
    tar --auto-compress -xf "$UNY_STAGE1_ARCHIVE"
elif [[ "${UNY_TEST_MODE:-yes}" == "yes" ]]; then
    echo "Downloading latest Stage 1 test release from $UNY_TEST_REPO..."
    stage1_tag="$(gh release list -R "$UNY_TEST_REPO" --limit 50 --json tagName -q '[.[] | select(.tagName | startswith("stage1-test-"))][0].tagName')"
    if [[ -z "$stage1_tag" || "$stage1_tag" == "null" ]]; then
        echo "No stage1-test-* release found in $UNY_TEST_REPO. Aborting." >&2
        exit 1
    fi
    uny_build_date_now="${stage1_tag#stage1-test-}"
    gh release download "$stage1_tag" -R "$UNY_TEST_REPO" -D /tmp/stage1-dl
    stage1_dl_file="$(find /tmp/stage1-dl -maxdepth 1 -type f | head -n 1)"
    tar --auto-compress -xf "$stage1_dl_file"
    rm -rf /tmp/stage1-dl
else
    stage1_release_url="$(curl -Ls -o /dev/null -w "%{url_effective}" https://github.com/unypkg/stage1/releases/latest)"
    stage1_download_url="$(echo "$stage1_release_url" | sed -e "s|/tag/|/download/|" -e "s|\([^/]*$\)|\1/\1.tar.xz|")"
    stage1_filename="$(echo "$stage1_release_url" | sed -e "s|.*/\([^/]*$\)|\1.tar.xz|")"
    wget -q "$stage1_download_url"
    tar xf "$stage1_filename"
    rm "$stage1_filename"
fi

if [[ -n "${UNY_SOURCES_DIR:-}" && -d "$UNY_SOURCES_DIR" ]]; then
    echo "Populating $UNY/sources from $UNY_SOURCES_DIR"
    mkdir -p "$UNY/sources"
    cp -a "$UNY_SOURCES_DIR"/* "$UNY/sources/"
fi

# Refresh v2 unypkg scripts and chroot links on top of extracted stage1
mkdir -p /uny/pkg/unypkg /uny/etc /uny/build /uny/ver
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
    ln -sf /uny/pkg/unypkg/fn /uny/git/unypkg/fn
else
    /bin/unyp upd
fi

# Persist runtime flags into chroot (since unyc uses env -i)
mkdir -p /uny/uny/build
cat >/uny/uny/build/test_env.sh <<EOF
export UNY_RUN_TESTS="${UNY_RUN_TESTS}"
export UNY_TEST_MODE="${UNY_TEST_MODE}"
EOF

######################################################################################################################
######################################################################################################################
### Reenter Chroot

cat <<EOF


######################################################################################################################
######################################################################################################################

Building the base system in the chroot

######################################################################################################################
######################################################################################################################


EOF

unyc <<'EOFUNY3' || exit 1
set -evx
######################################################################################################################
######################################################################################################################
### In the Chroot

######################################################################################################################
## Uny setup

[[ -f /uny/paths/bin ]] && rm -rf /uny/paths/*

### Temporary standard headers
# Get paths from: echo | gcc -Wp,-v -x c++ - -fsyntax-only
# and echo | gcc -Wp,-v -x c - -fsyntax-only
touch /uny/paths/include-c-base
touch /uny/paths/include-cplus-base
c_include_base=(/usr/lib/gcc/x86_64-uny-linux-gnu/*)
cplus_include_base=(/usr/include/c++/*)
[[ -d /uny/include"${c_include_base[*]}" ]] && rm -rf /uny/include"${c_include_base[*]}"
mkdir -vp /uny/include"${c_include_base[*]}" /uny/include/usr/include/c++
cp -av "${c_include_base[*]}"/include /uny/include"${c_include_base[*]}"
cp -av "${c_include_base[*]}"/include-fixed /uny/include"${c_include_base[*]}"
cp -av "${cplus_include_base[*]}" /uny/include"${cplus_include_base[*]}"
echo -n "/uny/include${c_include_base[*]}/include:/uny/include${c_include_base[*]}/include-fixed" >/uny/paths/include-c-base
echo -n "/uny/include${cplus_include_base[*]}:/uny/include${cplus_include_base[*]}/x86_64-uny-linux-gnu:/uny/include${cplus_include_base[*]}/backward" >/uny/paths/include-cplus-base

######################################################################################################################
######################################################################################################################
### Building packages

# shellcheck source=/dev/null
source /uny/git/unypkg/fn
# shellcheck source=/dev/null
[[ -f /uny/build/test_env.sh ]] && source /uny/build/test_env.sh

######################################################################################################################
### Glibc

pkgname="glibc"

version_verbose_log_clean_unpack_cd

####################################################
### Start of individual build script

sed '/width -=/s/workend - string/number_length/' \
    -i stdio-common/vfprintf-process-arg.c

mkdir -v build
cd build || exit

echo "rootsbindir=/uny/pkg/$pkgname/$pkgver/sbin" >configparms

# Check how to automatically determin kernel version for this to automate future versions
../configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-werror \
    --enable-kernel=5.15 \
    --enable-stack-protector=strong \
    --disable-nscd \
    libc_cv_slibdir=/uny/pkg/"$pkgname"/"$pkgver"/lib

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" != "no" ]]; then
    make -j"$(nproc)" check
fi

# shellcheck disable=SC2016
sed '/test-installation/s@$(PERL)@echo not running@' -i ../Makefile

make install

sed "s|^RTLDLIST=.*|RTLDLIST=\"/uny/pkg/$pkgname/$pkgver/lib/ld-linux-x86-64.so.2\"|" -i /uny/pkg/"$pkgname"/"$pkgver"/bin/ldd

add_to_paths_files

cp -v ../nscd/nscd.conf /etc/nscd.conf
mkdir -pv /var/cache/nscd

mkdir -pv /uny/pkg/"$pkgname"/"$pkgver"/lib/locale

uny_env_paths

localedef -i POSIX -f UTF-8 C.UTF-8 2>/dev/null || true
localedef -i cs_CZ -f UTF-8 cs_CZ.UTF-8
localedef -i de_DE -f ISO-8859-1 de_DE
localedef -i de_DE@euro -f ISO-8859-15 de_DE@euro
localedef -i de_DE -f UTF-8 de_DE.UTF-8
localedef -i el_GR -f ISO-8859-7 el_GR
localedef -i en_GB -f ISO-8859-1 en_GB
localedef -i en_GB -f UTF-8 en_GB.UTF-8
localedef -i en_HK -f ISO-8859-1 en_HK
localedef -i en_PH -f ISO-8859-1 en_PH
localedef -i en_US -f ISO-8859-1 en_US
localedef -i en_US -f UTF-8 en_US.UTF-8
localedef -i es_ES -f ISO-8859-15 es_ES@euro
localedef -i es_MX -f ISO-8859-1 es_MX
localedef -i fa_IR -f UTF-8 fa_IR
localedef -i fr_FR -f ISO-8859-1 fr_FR
localedef -i fr_FR@euro -f ISO-8859-15 fr_FR@euro
localedef -i fr_FR -f UTF-8 fr_FR.UTF-8
localedef -i is_IS -f ISO-8859-1 is_IS
localedef -i is_IS -f UTF-8 is_IS.UTF-8
localedef -i it_IT -f ISO-8859-1 it_IT
localedef -i it_IT -f ISO-8859-15 it_IT@euro
localedef -i it_IT -f UTF-8 it_IT.UTF-8
localedef -i ja_JP -f EUC-JP ja_JP
localedef -i ja_JP -f SHIFT_JIS ja_JP.SJIS 2>/dev/null || true
localedef -i ja_JP -f UTF-8 ja_JP.UTF-8
localedef -i nl_NL@euro -f ISO-8859-15 nl_NL@euro
localedef -i ru_RU -f KOI8-R ru_RU.KOI8-R
localedef -i ru_RU -f UTF-8 ru_RU.UTF-8
localedef -i se_NO -f UTF-8 se_NO.UTF-8
localedef -i ta_IN -f UTF-8 ta_IN.UTF-8
localedef -i tr_TR -f UTF-8 tr_TR.UTF-8
localedef -i zh_CN -f GB18030 zh_CN.GB18030
localedef -i zh_HK -f BIG5-HKSCS zh_HK.BIG5-HKSCS
localedef -i zh_TW -f UTF-8 zh_TW.UTF-8

cat >/etc/nsswitch.conf <<"EOF"
# Begin /etc/nsswitch.conf

passwd: files
group: files
shadow: files

hosts: files dns
networks: files

protocols: files
services: files
ethers: files
rpc: files

# End /etc/nsswitch.conf
EOF

tar -xf ../../tzdata*.tar.gz

ZONEINFO=/uny/pkg/$pkgname/$pkgver/share/zoneinfo
mkdir -pv "$ZONEINFO"/{posix,right}

for tz in etcetera southamerica northamerica europe africa antarctica \
    asia australasia backward; do
    zic -L /dev/null -d "$ZONEINFO" ${tz}
    zic -L /dev/null -d "$ZONEINFO"/posix ${tz}
    zic -L leapseconds -d "$ZONEINFO"/right ${tz}
done

cp -v zone.tab zone1970.tab iso3166.tab "$ZONEINFO"
zic -d "$ZONEINFO" -p America/New_York
unset ZONEINFO

ln -sfv /uny/pkg/"$pkgname"/"$pkgver"/share/zoneinfo/Europe/Berlin /etc/localtime

dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Prepare gcc libs until replaced with gcc's below

gcc_ver="$(echo /sources/gcc-* | grep -Eo "gcc-[^0-9]*(([0-9]+\.)*[0-9]+)" | sort -u | sed "s|gcc-||")"
mkdir -pv /uny/pkg/gcc/"${gcc_ver}-1"/lib
cp -av /usr/lib/libstdc++.so* /uny/pkg/gcc/"${gcc_ver}-1"/lib/
cp -av /usr/lib/libgcc_s.so* /uny/pkg/gcc/"${gcc_ver}-1"/lib/

pkgname="gcc"
pkgver="${gcc_ver}-1"
add_to_paths_files

######################################################################################################################
### Linux API Headers
pkgname="linux-api-headers"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

make mrproper
make headers

find usr/include -type f ! -name '*.h' -delete
mkdir -pv /uny/pkg/"$pkgname"/"$pkgver"
cp -rv usr/include /uny/pkg/"$pkgname"/"$pkgver"

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Patchelf
pkgname="patchelf"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc
get_include_paths_temp

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### zLib
pkgname="zlib"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

rm -fv /uny/pkg/"$pkgname"/"$pkgver"/lib/libz.a

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Bzip2
pkgname="bzip2"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

# shellcheck disable=SC2016
sed -i 's@\(ln -s -f \)$(PREFIX)/bin/@\1@' Makefile
sed -i "s@(PREFIX)/man@(PREFIX)/share/man@g" Makefile

make CC="gcc $LDFLAGS" CFLAGS="$ldflags -fpic -fPIC -Wall -Winline -O2 -g -D_FILE_OFFSET_BITS=64" -f Makefile-libbz2_so
make clean

make CC="gcc $LDFLAGS" CFLAGS="$ldflags -Wall -Winline -O2 -g -D_FILE_OFFSET_BITS=64" -j"$(nproc)"
make PREFIX=/uny/pkg/"$pkgname"/"$pkgver" install

cp -av libbz2.so.* /uny/pkg/"$pkgname"/"$pkgver"/lib
ln -sv libbz2.so.1.0.8 /uny/pkg/"$pkgname"/"$pkgver"/lib/libbz2.so

cp -v bzip2-shared /uny/pkg/"$pkgname"/"$pkgver"/bin/bzip2
for i in bzcat bunzip2; do
    ln -sfv bzip2 /uny/pkg/"$pkgname"/"$pkgver"/bin/"$i"
done

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### XZ
pkgname="xz"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers
get_include_paths_temp

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/xz

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make check -j"$(nproc)"
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Zstd
pkgname="zstd"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers zlib xz
get_include_paths_temp

####################################################
### Start of individual build script

make prefix=/uny/pkg/"$pkgname"/"$pkgver" -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make check -j"$(nproc)"
fi
make prefix=/uny/pkg/"$pkgname"/"$pkgver" install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### File
pkgname="file"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers zlib bzip2 xz zstd

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make check -j"$(nproc)"
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Ncurses
pkgname="ncurses"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers
get_include_paths_temp

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --with-shared \
    --without-debug \
    --without-normal \
    --with-cxx-shared \
    --enable-pc-files \
    --enable-widec \
    --with-pkg-config-libdir=/uny/pkg/"$pkgname"/"$pkgver"/lib/pkgconfig

make -j"$(nproc)"
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Readline
pkgname="readline"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers ncurses
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

if compgen -G "../readline-*.patch" >/dev/null; then
    patch -Np1 -i ../readline-*.patch
fi

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --with-curses \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/readline

make SHLIB_LIBS="-lncursesw" -j"$(nproc)"
make SHLIB_LIBS="-lncursesw" install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### M4
pkgname="m4"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers
get_include_paths_temp

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make check -j"$(nproc)"
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Bc
pkgname="bc"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers readline
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

CC='gcc -std=c99' ./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" -G -O3 -r

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make test -j"$(nproc)"
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Flex
pkgname="flex"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers m4
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

sed -i "/math.h/a #include <malloc.h>" src/flexdef.h

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/flex \
    --disable-static

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make check -j"$(nproc)"
fi
make install

ln -sv flex /uny/pkg/"$pkgname"/"$pkgver"/bin/lex

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

if [[ "${UNY_RUN_TESTS:-no}" != "no" ]]; then
######################################################################################################################
### Tcl
pkgname="tcl"
rm -f /sources/"$pkgname"*html.tar*

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers zlib
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

pkgshortver="$(echo "$pkgver" | sed -nre 's|^[^0-9]*(([0-9]+\.){1}[0-9]+).*|\1|p')"

SRCDIR=$(pwd)
cd unix || exit
./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --mandir=/uny/pkg/"$pkgname"/"$pkgver"/share/man

make -j"$(nproc)"

sed -e "s|$SRCDIR/unix|/uny/pkg/$pkgname/$pkgver/lib|" \
    -e "s|$SRCDIR|/uny/pkg/$pkgname/$pkgver/include|" \
    -i tclConfig.sh

tdbcver="$(echo pkgs/tdbc[0-9].* | sed -nre 's/^[^0-9]*(([0-9]+\.)*[0-9]+).*/\1/p')"

sed -e "s|$SRCDIR/unix/pkgs/tdbc$tdbcver|/uny/pkg/$pkgname/$pkgver/lib/tdbc$tdbcver|" \
    -e "s|$SRCDIR/pkgs/tdbc$tdbcver/generic|/uny/pkg/$pkgname/$pkgver/include|" \
    -e "s|$SRCDIR/pkgs/tdbc$tdbcver/library|/uny/pkg/$pkgname/$pkgver/lib/tcl$pkgshortver|" \
    -e "s|$SRCDIR/pkgs/tdbc$tdbcver|/uny/pkg/$pkgname/$pkgver/include|" \
    -i pkgs/tdbc"$tdbcver"/tdbcConfig.sh

itclver="$(echo pkgs/itcl[0-9].* | sed -nre 's/^[^0-9]*(([0-9]+\.)*[0-9]+).*/\1/p')"

sed -e "s|$SRCDIR/unix/pkgs/itcl$itclver|/uny/pkg/$pkgname/$pkgver/lib/itcl$itclver|" \
    -e "s|$SRCDIR/pkgs/itcl$itclver/generic|/uny/pkg/$pkgname/$pkgver/include|" \
    -e "s|$SRCDIR/pkgs/itcl$itclver|/uny/pkg/$pkgname/$pkgver/include|" \
    -i pkgs/itcl"$itclver"/itclConfig.sh

unset SRCDIR

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" test
fi
make install

chmod -v u+w /uny/pkg/"$pkgname"/"$pkgver"/lib/libtcl"$pkgshortver".so

make install-private-headers

ln -sfv tclsh"$pkgshortver" /uny/pkg/"$pkgname"/"$pkgver"/bin/tclsh

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Expect
pkgname="expect"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers tcl
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

tcldir=(/uny/pkg/tcl/*)

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --with-tcl="${tcldir[*]}"/lib \
    --enable-shared \
    --mandir=/uny/pkg/"$pkgname"/"$pkgver"/share/man \
    --with-tclinclude="${tcldir[*]}"/include

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make test -j"$(nproc)"
fi
make install

ln -svf expect"${pkgver%-*}"/libexpect"${pkgver%-*}".so /uny/pkg/"$pkgname"/"$pkgver"/lib

tcldir1=(/uny/pkg/tcl/*/lib/tcl*.*)
tcldir2=(/uny/pkg/tcl/*/lib/tcl*)
ln -svf "${tcldir1[@]}" /uny/pkg/"$pkgname"/"$pkgver"/lib/
ln -svf "${tcldir2[@]}" /uny/pkg/"$pkgname"/"$pkgver"/lib/

if [[ -e /uny/pkg/tcl/*/bin/expect ]]; then
    mv -v /uny/pkg/tcl/*/bin/expect /uny/pkg/expect/*/bin/
fi

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### DejaGNU
pkgname="dejagnu"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers tcl expect
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

mkdir -v build
cd build || exit

../configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"
makeinfo --html --no-split -o doc/dejagnu.html ../doc/dejagnu.texi
makeinfo --plaintext -o doc/dejagnu.txt ../doc/dejagnu.texi

make -j"$(nproc)" install
install -v -dm755 /uny/pkg/"$pkgname"/"$pkgver"/share/doc/dejagnu
install -v -m644 doc/dejagnu.{html,txt} /uny/pkg/"$pkgname"/"$pkgver"/share/doc/dejagnu

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make -j"$(nproc)" check
fi

manual_deps=("tcl" "expect")

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end
fi

######################################################################################################################
### Binutils
pkgname="binutils"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers zlib zstd gcc
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

if [[ "${UNY_RUN_TESTS:-no}" != "no" ]]; then
    expect -c "spawn ls" || exit 1
fi

mkdir -v build
cd build || exit

../configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --sysconfdir=/etc \
    --enable-gold \
    --enable-ld=default \
    --enable-plugins \
    --enable-shared \
    --disable-werror \
    --enable-64-bit-bfd \
    --with-system-zlib

make tooldir=/uny/pkg/"$pkgname"/"$pkgver" -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" != "no" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -k -j"$(nproc)" check
fi
make tooldir=/uny/pkg/"$pkgname"/"$pkgver" install

rm -fv /uny/pkg/"$pkgname"/"$pkgver"/lib/lib{bfd,ctf,ctf-nobfd,sframe,opcodes}.a
rm -fv /uny/pkg/"$pkgname"/"$pkgver"/share/man/man1/{gprofng,gp-*}.1

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### GMP
pkgname="gmp"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc m4
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

cp -v configfsf.guess config.guess
cp -v configfsf.sub config.sub
sed -i '/long long t1;/,+1s/()/(...)/' configure

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --enable-cxx \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/gmp

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make html -j"$(nproc)"
    LD_LIBRARY_PATH="$build_deps/lib" make check 2>&1 | tee gmp-check-log -j"$(nproc)"
    awk '/# PASS:/{total+=$3} ; END{print total}' gmp-check-log
    make install-html
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### MPFR
pkgname="mpfr"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gmp
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

sed -e 's/+01,234,567/+1,234,567 /' \
    -e 's/13.10Pd/13Pd/' \
    -i tests/tsprintf.c

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --enable-thread-safe \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/mpfr

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make -j"$(nproc)" html
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
    make install-html
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### MPC
pkgname="mpc"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gmp mpfr
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/mpc

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make -j"$(nproc)" html
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
    make install-html
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Gettext
pkgname="gettext"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc ncurses
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/gettext

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi

make install
chmod -v 0755 /uny/pkg/"$pkgname"/"$pkgver"/lib/preloadable_libintl.so

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Attr
pkgname="attr"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gettext
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --sysconfdir=/etc \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/attr

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Acl
pkgname="acl"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc attr gettext
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/acl

make -j"$(nproc)"

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Libcap
pkgname="libcap"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc attr
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

sed -i '/install -m.*STA/d' libcap/Makefile

make prefix=/uny/pkg/"$pkgname"/"$pkgver" lib=lib -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" test
fi

make prefix=/uny/pkg/"$pkgname"/"$pkgver" lib=lib install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Libxcrypt
pkgname="libxcrypt"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

if [[ -f lib/crypt-sm3-yescrypt.c ]]; then
    sed -i '/strchr/s/const//' lib/crypt-{sm3,gost}-yescrypt.c
fi

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --enable-hashes=strong,glibc \
    --enable-obsolete-api=no \
    --disable-static \
    --disable-failure-tokens

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Shadow
pkgname="shadow"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc attr acl libxcrypt
get_include_paths_temp

####################################################
### Start of individual build script

unset LD_RUN_PATH

# shellcheck disable=2016
sed -i 's/groups$(EXEEXT) //' src/Makefile.in
find man -name Makefile.in -exec sed -i 's/groups\.1 / /' {} \;
find man -name Makefile.in -exec sed -i 's/getspnam\.3 / /' {} \;
find man -name Makefile.in -exec sed -i 's/passwd\.5 / /' {} \;

sed -e 's:#ENCRYPT_METHOD DES:ENCRYPT_METHOD SHA512:' \
    -e 's@#\(SHA_CRYPT_..._ROUNDS 5000\)@\100@' \
    -e 's:/var/spool/mail:/var/mail:' \
    -e '/PATH=/{s@/sbin:@@;s@/bin:@@}' \
    -i etc/login.defs

touch /usr/bin/passwd
./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --sysconfdir=/etc \
    --disable-static \
    --with-{b,yes}crypt \
    --without-libbsd \
    --with-group-name-max-length=32

make -j"$(nproc)"

make exec_prefix=/uny/pkg/"$pkgname"/"$pkgver" install
make -C man install-man

add_to_paths_files

pwconv
grpconv
mkdir -p /etc/default
useradd -D --gid 999
sed -i '/MAIL/s/yes/no/' /etc/default/useradd
sed -i '/SHELL/s/\/bin\/bash/\/usr\/bin\/env bash/' /etc/default/useradd

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### GCC
pkgname="gcc"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers zlib zstd gmp mpfr mpc binutils
get_include_paths

####################################################
### Start of individual build script

case $(uname -m) in
x86_64)
    sed -e '/m64=/s/lib64/lib/' \
        -i.orig gcc/config/i386/t-linux64
    ;;
esac

# Change dynamic linker definition in source code
glibc_dir=(/uny/pkg/glibc/*/lib)
glibc_dir_fixed="${glibc_dir//\//\\\/}"
sed -e "s|lib64|lib|" -e "s|libx32|lib|" -e "/GLIBC_DYNAMIC_LINKER/s/\/lib/$glibc_dir_fixed/" -i gcc/config/i386/linux64.h gcc/config/i386/linux.h
cat gcc/config/i386/linux64.h gcc/config/i386/linux.h

mkdir -v build
cd build || exit

../configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    LD=ld \
    --enable-languages=c,c++ \
    --enable-default-pie \
    --enable-default-ssp \
    --disable-multilib \
    --disable-bootstrap \
    --disable-fixincludes \
    --with-system-zlib \
    --with-linker-hash-style=gnu

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    ulimit -s 32768
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make -k -j$(nproc) check"
    chown -R root:root .
fi

make install

gcc_upstream="${pkgver%-*}"
ln -sv gcc /uny/pkg/gcc/"$pkgver"/bin/cc
ln -svr /uny/pkg/gcc/"$pkgver"/bin/cpp /uny/pkg/"$pkgname"/"$pkgver"/lib
mkdir -pv /uny/pkg/binutils/*/lib/bfd-plugins
ln -sfv /uny/pkg/gcc/"$pkgver"/libexec/gcc/"$(/uny/pkg/gcc/"$pkgver"/bin/gcc -dumpmachine)"/"$gcc_upstream"/liblto_plugin.so \
    /uny/pkg/binutils/*/lib/bfd-plugins/

echo -n "/uny/pkg/gcc/$pkgver/include:/uny/pkg/gcc/$pkgver/include/c++/$gcc_upstream" >/uny/paths/include-cplus

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Link time library setup (v2: no global ldconfig across /uny/pkg; rely purely on $ORIGIN/../dep)
ln -svf /etc/ld.so.conf /uny/pkg/glibc/*/etc/ 2>/dev/null || true

######################################################################################################################
### Pkgconf
pkgname="pkgconf"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --disable-static \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/pkgconf

make -j"$(nproc)"
make install

ln -sv pkgconf /uny/pkg/"$pkgname"/"$pkgver"/bin/pkg-config
ln -sv pkgconf.1 /uny/pkg/"$pkgname"/"$pkgver"/share/man/man1/pkg-config.1

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Sed
pkgname="sed"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc acl attr gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make -j"$(nproc)" html
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make -j$(nproc) check"
    chown -R root:root .
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Bison
pkgname="bison"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc m4 gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/bison

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Grep
pkgname="grep"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

sed -i "s/echo/#echo/" src/egrep.sh

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Bash
pkgname="bash"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc ncurses readline bison
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --without-bash-malloc \
    --with-installed-readline \
    --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/bash

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    chown -R tester .
    su -s expect tester <<EOF
set timeout -1
spawn make tests
expect eof
lassign [wait] _ _ _ value
exit $value
EOF
    chown -R root:root .
fi
make install

ln -sv bash /uny/pkg/"$pkgname"/"$pkgver"/bin/sh

tee /bin/bash <<'EOF'
#!/usr/bin/env bash 
exec bash "$@"
EOF
chmod +x /bin/bash
ln -sfv bash /bin/sh

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end
EOFUNY3

######################################################################################################################
######################################################################################################################
### Exit and reenter chroot to use new bash

cat <<EOF


######################################################################################################################
######################################################################################################################

Building the rest with the new bash being used

######################################################################################################################
######################################################################################################################


EOF

unyc <<'EOFUNY4' || exit 1
set -evx
# shellcheck source=/dev/null
source /uny/git/unypkg/fn
# shellcheck source=/dev/null
[[ -f /uny/build/test_env.sh ]] && source /uny/build/test_env.sh

######################################################################################################################
### Libtool
pkgname="libtool"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc m4
get_include_paths

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" -k check
fi
make install

rm -fv /uny/pkg/"$pkgname"/"$pkgver"/lib/libltdl.a

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Less
pkgname="less"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc ncurses
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" --sysconfdir=/etc

make -j"$(nproc)"

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Perl
pkgname="perl"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc zlib bzip2 libxcrypt less
get_include_paths

####################################################
### Start of individual build script

export BUILD_ZLIB=False
export BUILD_BZIP2=0

less_bin=(/uny/pkg/less/*/bin/less)

sh Configure -des \
    -Dprefix=/uny/pkg/"$pkgname"/"$pkgver" \
    -Dvendorprefix=/uny/pkg/"$pkgname"/"$pkgver" \
    -Dprivlib=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/core_perl \
    -Darchlib=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/core_perl \
    -Dsitelib=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/site_perl \
    -Dsitearch=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/site_perl \
    -Dvendorlib=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/vendor_perl \
    -Dvendorarch=/uny/pkg/"$pkgname"/"$pkgver"/lib/perl5/vendor_perl \
    -Dman1dir=/uny/pkg/"$pkgname"/"$pkgver"/share/man/man1 \
    -Dman3dir=/uny/pkg/"$pkgname"/"$pkgver"/share/man/man3 \
    -Dpager="${less_bin[*]} -isR" \
    -Dldflags="$LDFLAGS" \
    -Duseshrplib \
    -Dusethreads

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" TEST_JOBS=$(nproc) make test_harness
fi
make install

unset BUILD_ZLIB BUILD_BZIP2

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Autoconf
pkgname="autoconf"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc m4 perl
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Automake
pkgname="automake"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc m4 perl autoconf
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" --docdir=/uny/pkg/"$pkgname"/"$pkgver"/share/doc/automake

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j$(($(nproc) > 4 ? $(nproc) : 4)) check
fi
make install

# Link libtool m4 files
automake_aclocal_dir=(/uny/pkg/automake/*/share/aclocal/)
echo "/uny/pkg/*/*/share/aclocal" >"${automake_aclocal_dir[0]}"dirlist

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Coreutils
pkgname="coreutils"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc acl attr gmp libcap gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

if compgen -G "../${pkgname}-*.patch" >/dev/null; then
    patch -Np1 -i ../"$pkgname"-*.patch
    autoreconf -fiv
fi

FORCE_UNSAFE_CONFIGURE=1 ./configure \
    --prefix=/uny/pkg/"$pkgname"/"$pkgver" \
    --enable-no-install-program=kill,uptime

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    make NON_ROOT_USERNAME=tester -j"$(nproc)" check-root
    groupadd -g 102 dummy -U tester
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make RUN_EXPENSIVE_TESTS=yes check"
    groupdel dummy
    chown -R root .
fi

make install

mkdir -pv /uny/pkg/"$pkgname"/"$pkgver"/share/man/man8
mv -v /uny/pkg/"$pkgname"/"$pkgver"/share/man/man1/chroot.1 /uny/pkg/"$pkgname"/"$pkgver"/share/man/man8/chroot.8
sed -i 's/"1"/"8"/' /uny/pkg/"$pkgname"/"$pkgver"/share/man/man8/chroot.8

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Diffutils
pkgname="diffutils"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Gawk
pkgname="gawk"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gmp mpfr readline gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

sed -i 's/extras//' Makefile.in

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make check"
    chown -R root:root .
fi

rm -f /usr/bin/gawk-5.3.0
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Findutils
pkgname="findutils"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver" --localstatedir=/var/lib/locate

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make -j$(nproc) check"
    chown -R root .
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Gzip
pkgname="gzip"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Make
pkgname="make"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"

if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    chown -R tester .
    su tester -c "PATH=$PATH LD_LIBRARY_PATH=$build_deps/lib make check"
    chown -R root:root .
fi

make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Patch
pkgname="patch"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc attr
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Tar
pkgname="tar"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc acl attr gettext
get_include_paths

####################################################
### Start of individual build script

unset LD_RUN_PATH

FORCE_UNSAFE_CONFIGURE=1 \
    ./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

######################################################################################################################
### Texinfo
pkgname="texinfo"

version_verbose_log_clean_unpack_cd
get_env_var_values glibc linux-api-headers gcc ncurses perl gettext
get_include_paths

####################################################
### Start of individual build script

./configure --prefix=/uny/pkg/"$pkgname"/"$pkgver"

make -j"$(nproc)"
if [[ "${UNY_RUN_TESTS:-no}" == "yes" ]]; then
    LD_LIBRARY_PATH="$build_deps/lib" make -j"$(nproc)" check
fi
make install
make TEXMF=/uny/pkg/"$pkgname"/"$pkgver"/share/texmf install-tex

####################################################
### End of individual build script

add_to_paths_files
dependencies_file_and_unset_vars
cleanup_verbose_off_timing_end

set -vx
######################################################################################################################
######################################################################################################################
### System cleanup inside chroot

echo "Removing temporary build tools"
# shellcheck disable=SC2114
rm -rf /{bin,sbin,lib,lib64,usr,media,mnt,opt,srv,boot}

### Setup v2 UsrMerge skeleton
mkdir -pv /usr/lib
ln -sfn usr/bin /bin
ln -sfn usr/bin /sbin
ln -sfn usr/lib /lib
ln -sfn usr/lib /lib64
ln -sfn /uny/nux/bin /usr/bin
ln -sfn bin /usr/sbin
ln -sfn /uny/etc /etc/uny
EOFUNY4

######################################################################################################################
######################################################################################################################
### Host-side v2 finalization, RPATH depth normalization, generation materialization & verification

cat <<EOF


######################################################################################################################
######################################################################################################################

Finalizing v2 layout, generating snapshot manifest, and verifying packages

######################################################################################################################
######################################################################################################################


EOF

set -vx

# Normalize RPATH and PT_INTERP across all packages using host patchelf (covers packages built before patchelf, e.g. glibc)
glibc_ld="$(uny_glibc_ld 2>/dev/null || true)"
for pkgdir in "$UNY"/pkg/*/*; do
    [[ -d "$pkgdir" && "$(basename "$(dirname "$pkgdir")")" != "unypkg" ]] || continue
    pkg_name="$(basename "$(dirname "$pkgdir")")"
    while IFS= read -r -d '' f; do
        uny_is_elf "$f" || continue
        if [[ "$pkg_name" != "glibc" ]]; then
            strip --strip-unneeded "$f" 2>/dev/null || true
        fi
        target_rpath="$(uny_relative_dep_rpath "$pkgdir" "$f")"
        current_rpath="$(patchelf --print-rpath "$f" 2>/dev/null || true)"
        if [[ "$current_rpath" != "$target_rpath" ]]; then
            patchelf --set-rpath "$target_rpath" "$f" 2>/dev/null || true
        fi
        if [[ "$pkg_name" != "glibc" && -n "$glibc_ld" ]]; then
            current_interp="$(patchelf --print-interpreter "$f" 2>/dev/null || true)"
            if [[ -n "$current_interp" && "$current_interp" != "$glibc_ld" ]]; then
                patchelf --set-interpreter "$glibc_ld" "$f" 2>/dev/null || true
            fi
        fi
    done < <(find "$pkgdir" -path "$pkgdir/dep" -prune -o -path "$pkgdir/meta" -prune -o -type f -print0)
done

# Generate /uny/ver/manifest and materialize initial generation /uny/ver/<snapshot>-0 + /uny/nux
mkdir -p "$UNY"/ver "$UNY"/etc "$UNY"/build
: >"$UNY"/ver/manifest
: >"$UNY"/ver/local
for pkgdir in "$UNY"/pkg/*/*; do
    [[ -d "$pkgdir" ]] || continue
    pkg_name="$(basename "$(dirname "$pkgdir")")"
    [[ "$pkg_name" == "unypkg" ]] && continue
    pkg_ver="$(basename "$pkgdir")"
    echo "unypkg/${pkg_name}/${pkg_ver}" >>"$UNY"/ver/manifest
done
sort -u "$UNY"/ver/manifest -o "$UNY"/ver/manifest

uny_materialize_generation "${uny_snapshot_ver}-l0" "$UNY/ver/manifest" "$UNY/ver/local"

# Verify inside chroot that all binaries in /uny/nux/bin and /uny/pkg/*/* resolve without broken links or missing libs
verify_report="${UNY_ARTIFACT_DIR:-/tmp/uny-artifacts}/verify-${uny_snapshot_ver}.txt"
mkdir -p "$(dirname "$verify_report")"
unyc <<'EOFUNY_VERIFY' >"$verify_report" 2>&1 || verify_rc=$?
/uny/pkg/unypkg/bin/unyp status
/uny/pkg/unypkg/bin/unyp verify
EOFUNY_VERIFY
cat "$verify_report"
if [[ "${verify_rc:-0}" -ne 0 ]]; then
    echo "v2 verification failed!" >&2
    exit "$verify_rc"
fi

mkdir -pv /var/uny/build
mv -v "$UNY"/sources /var/uny/sources
rm -rf "$UNY"/uny/include

cd "$UNY" || exit 1
artifact_dir="${UNY_ARTIFACT_DIR:-/tmp/uny-artifacts}"
mkdir -p "$artifact_dir"
cp -a "$UNY"/ver/manifest "$artifact_dir/manifest-${uny_snapshot_ver}.txt"

if [[ "${UNY_ARCHIVE_FORMAT:-zst}" == "zst" ]]; then
    logs_archive="${artifact_dir}/unypkg-base-test-logs-${uny_snapshot_ver}.tar.zst"
    base_archive="${artifact_dir}/unypkg-base-test-${uny_snapshot_ver}.tar.zst"
    tar --zstd -cpf "$logs_archive" uny/build/logs
    mv -v "$UNY"/uny/build/logs /var/uny/build/logs
    tar --exclude='./tmp' --zstd -cpf "$base_archive" .
else
    logs_archive="${artifact_dir}/unypkg-base-test-logs-${uny_snapshot_ver}.tar.xz"
    base_archive="${artifact_dir}/unypkg-base-test-${uny_snapshot_ver}.tar.xz"
    XZ_OPT="--threads=0" tar -cJpf "$logs_archive" uny/build/logs
    mv -v "$UNY"/uny/build/logs /var/uny/build/logs
    XZ_OPT="-9 --threads=0" tar --exclude='./tmp' -cJpf "$base_archive" .
fi

if [[ "${UNY_TEST_MODE:-yes}" == "yes" ]]; then
    if [[ "${UNY_PUBLISH_RELEASE:-yes}" == "yes" && -n "${GH_TOKEN:-}" ]]; then
        uny_ensure_test_repo "$UNY_TEST_REPO"
        gh -R "$UNY_TEST_REPO" release create "base-test-${uny_snapshot_ver}" --prerelease --generate-notes \
            "$base_archive" "$logs_archive" "$artifact_dir/manifest-${uny_snapshot_ver}.txt" "$verify_report"
    fi
else
    gh -R unypkg/base release create "$uny_build_date_now" --generate-notes "$logs_archive" "$base_archive"
fi
