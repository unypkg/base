#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2154

## unypkg base system source collector (cached & incremental)
# Fail fast on wget/curl/git failures without breaking grep pipelines

if [[ $EUID -gt 0 ]]; then
    echo "Not root, exiting..." >&2
    exit 1
fi

[[ -f UNY_AUTO_PAT ]] && UNY_AUTO_PAT="$(cat UNY_AUTO_PAT)"
export UNY_AUTO_PAT
[[ -f GH_TOKEN ]] && GH_TOKEN="$(cat GH_TOKEN)"
export GH_TOKEN

export UNY="${UNY:-/uny}"
export UNY_TEST_MODE="${UNY_TEST_MODE:-yes}"
export UNY_CREATE_REPOS="${UNY_CREATE_REPOS:-no}"
export UNY_CHECK_NEWER="${UNY_CHECK_NEWER:-no}"
export UNY_ARCHIVE_FORMAT="${UNY_ARCHIVE_FORMAT:-zst}"
export UNY_RUN_TESTS="${UNY_RUN_TESTS:-no}"
export UNY_UNYPKG_REF="${UNY_UNYPKG_REF:-test}"
export UNY_TOOLCHAIN_SOURCE="${UNY_TOOLCHAIN_SOURCE:-stable-lfs}"

if [[ ! -f /uny/git/unypkg/fn ]]; then
    apt-get update && apt-get install -y curl wget git zstd autoconf automake libtool gettext autopoint xz-utils bzip2 make
    mkdir -p /uny/pkg/unypkg /uny/git/unypkg
    if [[ -n "${UNY_UNYPKG_DIR:-}" && -d "$UNY_UNYPKG_DIR" ]]; then
        cp -a "$UNY_UNYPKG_DIR"/* /uny/pkg/unypkg/
        ln -sf /uny/pkg/unypkg/fn /uny/git/unypkg/fn
    else
        UNY_ALLOW_REINSTALL=yes UNY_V2=yes wget -qO- "https://raw.githubusercontent.com/unypkg/unypkg/refs/heads/${UNY_UNYPKG_REF}/inst" | sh
    fi
fi

source /uny/git/unypkg/fn
# fn enables nullglob, which would strip unquoted git ls-remote refspec globs (e.g. refs/tags/v1.4*)
shopt -u nullglob

# Fast, IPv4-preferred wget with 30s read-timeout, ftpmirror.gnu.org routing, and cache skip
wget() {
    local -a args=()
    local arg target_file=""
    for arg in "$@"; do
        if [[ "$arg" == https://ftp.gnu.org/gnu/* ]]; then
            args+=("${arg/https:\/\/ftp.gnu.org\/gnu\//https:\/\/ftpmirror.gnu.org\/gnu\/}")
        else
            args+=("$arg")
        fi
        if [[ "$arg" == http://* || "$arg" == https://* ]]; then
            target_file="$(basename "$arg")"
        fi
    done
    if [[ -n "$target_file" && -s "$target_file" ]]; then
        echo "Using cached tarball: $target_file"
        return 0
    fi
    command wget --prefer-family=IPv4 --connect-timeout=15 --read-timeout=30 --tries=5 --retry-connrefused "${args[@]}" ||
        command wget --prefer-family=IPv4 --connect-timeout=15 --read-timeout=30 --tries=3 "$@" || {
        echo "ERROR: wget failed for: $*" >&2
        exit 1
    }
}

curl() {
    command curl -4 --connect-timeout 15 --speed-time 30 --speed-limit 1024 --retry 4 --retry-delay 2 "$@"
}

uny_src_cached() {
    if [[ -f "vdet-${pkgname}" ]]; then
        local cached_ver cached_cid
        cached_ver="$(sed -n '1p' "vdet-${pkgname}")"
        cached_cid="$(sed -n '2p' "vdet-${pkgname}")"
        if [[ -n "$cached_ver" ]] && compgen -G "${pkgname}-${cached_ver}.tar.*" >/dev/null; then
            if [[ -n "${latest_commit_id:-}" && "$cached_cid" == "$latest_commit_id" ]]; then
                echo "Using cached source archive for ${pkgname}-${cached_ver}"
                return 0
            elif [[ -z "${latest_commit_id:-}" && -n "${latest_ver:-}" && "$cached_ver" == "$latest_ver" ]]; then
                echo "Using cached source archive for ${pkgname}-${cached_ver}"
                return 0
            fi
        fi
    fi
    return 1
}

# Incremental cache skip for cloned git repos when archive + vdet already exist
repo_clone_version_archive() {
    check_for_repo_and_create
    if uny_src_cached; then
        return 0
    fi
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
}

mkdir -pv "$UNY"/sources/unygit
chmod -v a+wt "$UNY"/sources
cd "$UNY"/sources || exit 1

uny_resolve_lfs_toolchain "$UNY_TOOLCHAIN_SOURCE" || echo "Warning: LFS toolchain lookup failed, falling back to upstream defaults"

######################################################################################################################
### glibc
pkgname="glibc"
if [[ -n "${LFS_GLIBC_VER:-}" ]] && git ls-remote --exit-code --heads https://sourceware.org/git/glibc.git "refs/heads/release/${LFS_GLIBC_VER}/master" >/dev/null 2>&1; then
    pkggit="https://sourceware.org/git/glibc.git refs/heads/release/${LFS_GLIBC_VER}/master"
else
    pkggit="https://sourceware.org/git/glibc.git refs/heads/release/*/master"
fi
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --heads --sort="v:refname" $pkggit | tail --lines=1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=4)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

## To-Do: Make test with git diff --binary for glibc-2.37 release and with security backports from release/2.37/master
repo_clone_version_archive

newesttimedatafile="$(curl https://data.iana.org/time-zones/releases/ | grep -Eo "\"tzdata[0-9]+[a-z]+.tar.gz\"" | sed 's|"||g' | sort --version-sort | tail -n 1)"
wget https://data.iana.org/time-zones/releases/"$newesttimedatafile"

######################################################################################################################
### Binutils
pkgname="binutils"
if [[ -n "${LFS_BINUTILS_VER:-}" ]] && git ls-remote --exit-code --heads https://sourceware.org/git/binutils-gdb.git "refs/heads/binutils-${LFS_BINUTILS_VER//./_}-branch" >/dev/null 2>&1; then
    pkggit="https://sourceware.org/git/binutils-gdb.git refs/heads/binutils-${LFS_BINUTILS_VER//./_}-branch"
else
    pkggit="https://sourceware.org/git/binutils-gdb.git refs/heads/binutils-$(git ls-remote --refs --sort="v:refname" https://sourceware.org/git/binutils-gdb.git refs/tags/binutils-[0-9_]* | tail -n 1 | grep -Eo "[0-9_]*" | tail -n 1 | grep -Eo "[0-9]_[0-9]*")-branch"
fi
gitdepth="--depth=25"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --heads --sort="v:refname" $pkggit | tail --lines=1)"
latest_ver="$(echo "$latest_head" | grep -o "[0-9_]*" | tail -n 1 | sed "s|_|.|")"

check_for_repo_and_create
latest_commit_id=""
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    latest_commit_id="$(git -C "$pkg_git_repo_dir" log --perl-regexp --author='^((?!GDB Administrator).*)$' -n 1 | grep "commit" | cut -d" " -f 2)"
    git -C "$pkg_git_repo_dir" checkout "$latest_commit_id"
    rm -r "$pkg_git_repo_dir"/{contrib,djunpack.bat,gdb,gdb*,libbacktrace,libdecnumber,multilib.am,readline,sim}
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### GCC + GCC-Shared
pkgname="gcc"
if [[ -n "${LFS_GCC_VER:-}" ]]; then
    gcc_major="${LFS_GCC_VER%%.*}"
    pkggit="https://gcc.gnu.org/git/gcc.git refs/tags/releases/gcc-${gcc_major}.*"
    # shellcheck disable=SC2086
    latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "releases/gcc-${gcc_major}\.[0-9]+\.[0-9]+$" | tail --lines=1)"
    if [[ -z "$latest_head" ]]; then
        pkggit="https://gcc.gnu.org/git/gcc.git refs/tags/releases/gcc-${LFS_GCC_VER}"
        # shellcheck disable=SC2086
        latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | tail --lines=1)"
    fi
else
    pkggit="https://gcc.gnu.org/git/gcc.git refs/tags/releases/gcc-13.2.0"
    # shellcheck disable=SC2086
    latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | tail --lines=1)"
fi
gitdepth="--depth=1"

latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=4 | sed "s|gcc-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"
pkggit="https://gcc.gnu.org/git/gcc.git refs/tags/releases/gcc-${latest_ver}"

repo_clone_version_archive

#pkgname="gcc"
#version_details

######################################################################################################################
######################################################################################################################
### Exit if Glibc, Binutils or GCC are not newer
#if [[ -f vdet-glibc-new || -f vdet-binutils-new || -f vdet-gcc-new ]]; then
#    echo "Continuing"
#else
#    echo "No new version of Glibc, Binutils or GCC found, exiting..."
#    exit
#fi

######################################################################################################################
### Linux API Headers
pkgname="linux-api-headers"
pkggit="https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git refs/heads/linux-rolling-stable"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --heads --sort="v:refname" $pkggit | tail --lines=1)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

## To-Do: Make test with git diff --binary for glibc-2.37 release and with security backports from release/2.37/master
check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    # shellcheck disable=SC2086,SC2154
    latest_ver="$(git ls-remote --refs --tags --sort="v:refname" $pkg_git_repo | grep -Ev "\-rc[0-9]" | grep -oE "[0-9]*(([0-9]+\.)*[0-9]+)" | tail -n 1)"
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### M4
pkgname="m4"
pkggit="https://https.git.savannah.gnu.org/git/m4.git refs/tags/v1.4*"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --sort="v:refname" $pkggit | grep -E "v1\.4\.[0-9]+$" | tail --lines=1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/m4/m4-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Ncurses
pkgname="ncurses"
pkggit="https://github.com/ThomasDickey/ncurses-snapshots.git refs/tags/*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --sort="v:refname" $pkggit | grep -E "v[0-9]_[0-9]+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed -e "s|v||" -e "s|_|.|")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Bash
pkgname="bash"
pkggit="https://https.git.savannah.gnu.org/git/bash.git refs/*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --tags --refs --sort="v:refname" $pkggit | grep -E "bash-[0-9].[0-9]$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed -e "s|bash-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Coreutils
pkgname="coreutils"
pkggit="https://https.git.savannah.gnu.org/git/coreutils.git refs/tags/v*"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --sort="v:refname" $pkggit | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/coreutils/coreutils-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Diffutils
pkgname="diffutils"
pkggit="https://https.git.savannah.gnu.org/git/diffutils.git refs/tags/v*"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/diffutils/diffutils-"$latest_ver".tar.xz

version_details

######################################################################################################################
### File
pkgname="file"
pkggit="https://github.com/file/file.git refs/tags/FILE*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed -e "s|FILE||" -e "s|_|.|")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    autoreconf -i
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### Findutils
pkgname="findutils"
pkggit="https://https.git.savannah.gnu.org/git/findutils.git refs/tags/v*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/findutils/findutils-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Gawk
pkgname="gawk"
pkggit="https://https.git.savannah.gnu.org/git/gawk.git refs/tags/gawk-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "gawk-[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|gawk-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Grep
pkgname="grep"
pkggit="https://https.git.savannah.gnu.org/git/grep.git refs/tags/v*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9].[0-9]+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/grep/grep-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Gzip
pkgname="gzip"
pkggit="https://https.git.savannah.gnu.org/git/gzip.git refs/tags/v*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9].[0-9]+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/gzip/gzip-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Make
pkgname="make"
pkggit="https://https.git.savannah.gnu.org/git/make.git refs/tags/[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/make/make-"$latest_ver".tar.gz

version_details

######################################################################################################################
### Patch
pkgname="patch"
pkggit="https://https.git.savannah.gnu.org/git/patch.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/patch/patch-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Sed
pkgname="sed"
pkggit="https://https.git.savannah.gnu.org/git/sed.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/sed/sed-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Tar
pkgname="tar"
pkggit="https://https.git.savannah.gnu.org/git/tar.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/tar/tar-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Xz
pkgname="xz"
pkggit="https://github.com/tukaani-project/xz.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    ./autogen.sh
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### Gettext
pkgname="gettext"
pkggit="https://https.git.savannah.gnu.org/git/gettext.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/gettext/gettext-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Bison
pkgname="bison"
pkggit="https://https.git.savannah.gnu.org/git/bison.git  refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/bison/bison-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Perl
pkgname="perl"
pkggit="https://github.com/Perl/perl5.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

# shellcheck disable=SC2086
versubnums="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 20 | grep -Eo "[^v0-9][.0-9]+\." | sed "s|\.||g" | sort -u)"
versubnum_even="$(for i in $versubnums; do if [[ $((i % 2)) -eq 0 ]]; then echo "$i"; fi; done)"
versubnum_even_latest="$(echo "$versubnum_even" | tail -n 1)"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" https://github.com/Perl/perl5.git refs/tags/v[0-9]."$versubnum_even_latest".* | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Python
pkgname="python"
pkggit="https://github.com/python/cpython.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9](.[0-9]+)[^a-z]+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Texinfo
pkgname="texinfo"
pkggit="https://https.git.savannah.gnu.org/git/texinfo.git refs/tags/texinfo-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "texinfo-[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|texinfo-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/texinfo/texinfo-"$latest_ver".tar.xz

version_details

######################################################################################################################
### zLib
pkgname="zlib"
pkggit="https://github.com/madler/zlib.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Bzip2
pkgname="bzip2"
pkggit="https://gitlab.com/bzip2/bzip2.git refs/tags/bzip2-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "bzip2-[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|bzip2-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Zstd
pkgname="zstd"
pkggit="https://github.com/facebook/zstd.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Readline
pkgname="readline"
pkggit="https://https.git.savannah.gnu.org/git/readline.git refs/tags/readline-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "readline-[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|readline-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Bc
pkgname="bc"
pkggit="https://github.com/gavinhoward/bc.git refs/tags/[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Flex
pkgname="flex"
pkggit="https://github.com/westes/flex.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://github.com/westes/flex/releases/download/v"$latest_ver"/flex-"$latest_ver".tar.gz

version_details

if [[ "${UNY_RUN_TESTS:-no}" != "no" ]]; then
######################################################################################################################
### Tcl
pkgname="tcl"
pkggit="https://github.com/tcltk/tcl.git refs/tags/core-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "core-[0-9](-[0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed -e "s|core-||" -e "s|-|.|g")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Expect
pkgname="expect"
expectver="5.45.4"
curl -LO https://prdownloads.sourceforge.net/expect/expect"$expectver".tar.gz
tar xf expect"$expectver".tar.gz
rm expect"$expectver".tar.gz
chown -R root:root expect"$expectver"
mv expect"$expectver" expect-"$expectver"
if [[ "${UNY_ARCHIVE_FORMAT:-zst}" == "zst" ]]; then
    tar --zstd -cf expect-"$expectver".tar.zst expect-"$expectver"
else
    XZ_OPT="--threads=0" tar -cJpf expect-"$expectver".tar.xz expect-"$expectver"
fi

latest_ver="$expectver"
latest_commit_id="$expectver"

check_for_repo_and_create
version_details

######################################################################################################################
### DejaGNU
pkgname="dejagnu"
pkggit="https://https.git.savannah.gnu.org/git/dejagnu.git refs/tags/dejagnu-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "dejagnu-[0-9](\.[0-9]+)+-release$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed -e "s|dejagnu-||" -e "s|-release||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive
fi

######################################################################################################################
### GMP
pkgname="gmp"

latest_pkg="$(curl -L https://ftp.gnu.org/gnu/gmp/ | tac | tac | grep -oE "gmp-.*.tar.xz\"" | sed "s|\"||" | sort --version-sort | tail -n 1)"
latest_ver="$(echo "$latest_pkg" | cut --delimiter='-' --fields=2 | sed "s|.tar.xz||")"
latest_commit_id="$latest_ver"

curl -LO https://ftp.gnu.org/gnu/gmp/"$latest_pkg"
tar xf "$latest_pkg"
chown -R root:root gmp-*

check_for_repo_and_create
version_details

######################################################################################################################
### MPFR
pkgname="mpfr"
pkggit="https://gitlab.inria.fr/mpfr/mpfr.git refs/tags/[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    autoreconf -i
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### MPC
pkgname="mpc"
pkggit="https://gitlab.inria.fr/mpc/mpc.git refs/tags/[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    autoreconf -i
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### Attr
pkgname="attr"
pkggit="https://https.git.savannah.gnu.org/git/attr.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://download.savannah.nongnu.org/releases/attr/attr-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Acl
pkgname="acl"
pkggit="https://https.git.savannah.gnu.org/git/acl.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://download.savannah.gnu.org/releases/acl/acl-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Libcap
pkgname="libcap"
pkggit="https://git.kernel.org/pub/scm/libs/libcap/libcap.git refs/tags/libcap-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "libcap-[0-9]\.[0-9]+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|libcap-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

repo_clone_version_archive

######################################################################################################################
### Libxcrypt
pkgname="libxcrypt"
pkggit="https://github.com/besser82/libxcrypt.git refs/tags/v*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]\.([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://github.com/besser82/libxcrypt/releases/download/v"$latest_ver"/libxcrypt-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Shadow
pkgname="shadow"
pkggit="https://github.com/shadow-maint/shadow.git refs/tags/[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "[0-9]\.([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3)"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://github.com/shadow-maint/shadow/releases/download/"$latest_ver"/shadow-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Pkg-config
pkgname="pkgconf"
pkggit="https://github.com/pkgconf/pkgconf refs/tags/pkgconf-[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "pkgconf-[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|pkgconf-||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    autoreconf -i
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### Libtool
libtool_stable_ver="$(
    curl -L https://ftp.gnu.org/gnu/libtool/ | tac | tac | grep -oE "libtool-.*.tar.xz\"" |
        sed -e "s|.tar.xz\"||" -e "s|libtool-||" | sort --version-sort | tail -n 1
)"

pkgname="libtool"
pkggit="https://https.git.savannah.gnu.org/git/libtool.git refs/tags/v${libtool_stable_ver}*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/libtool/libtool-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Less
pkgname="less"
pkggit="https://github.com/gwsw/less.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create
if ! uny_src_cached; then
    rm -f "${pkgname}"-*.tar.* "vdet-${pkgname}" "release-${pkgname}"
    git_clone_source_repo
    cd "$pkg_git_repo_dir" || exit
    make -f Makefile.aut distfiles
    cd "$UNY"/sources || exit 1
    version_details
    archiving_source
    rm -rf "${pkgname}-${latest_ver}"
fi

######################################################################################################################
### Autoconf
pkgname="autoconf"
pkggit="https://https.git.savannah.gnu.org/git/autoconf.git refs/tags/v[0-9.]*"
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/autoconf/autoconf-"$latest_ver".tar.xz

version_details

######################################################################################################################
### Automake
# shellcheck disable=SC2034
pkgname="automake"
pkggit="https://https.git.savannah.gnu.org/git/automake.git refs/tags/v[0-9.]*"
# shellcheck disable=SC2034
gitdepth="--depth=1"

### Get version info from git remote
# shellcheck disable=SC2086
latest_head="$(git ls-remote --refs --tags --sort="v:refname" $pkggit | grep -E "v[0-9]([.0-9]+)+$" | tail -n 1)"
latest_ver="$(echo "$latest_head" | cut --delimiter='/' --fields=3 | sed "s|v||")"
latest_commit_id="$(echo "$latest_head" | cut --fields=1)"

check_for_repo_and_create

wget https://ftp.gnu.org/gnu/automake/automake-"$latest_ver".tar.xz

version_details


find "$UNY/sources" -maxdepth 1 -mindepth 1 -type d ! -name unygit -exec rm -rf {} +
echo "Source collection complete in $UNY/sources"
