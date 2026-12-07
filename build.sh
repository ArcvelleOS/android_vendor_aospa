#!/usr/bin/env bash
# AOSPA build helper script

# red = errors, cyan = warnings, green = confirmations, blue = informational
# plain for generic text, bold for titles, reset flag at each end of line
# plain blue should not be used for readability reasons - use plain cyan instead
CLR_RST=$(tput sgr0)                        ## reset flag
CLR_RED=$CLR_RST$(tput setaf 1)             #  red, plain
CLR_GRN=$CLR_RST$(tput setaf 2)             #  green, plain
CLR_BLU=$CLR_RST$(tput setaf 4)             #  blue, plain
CLR_CYA=$CLR_RST$(tput setaf 6)             #  cyan, plain
CLR_BLD=$(tput bold)                        ## bold flag
CLR_BLD_RED=$CLR_RST$CLR_BLD$(tput setaf 1) #  red, bold
CLR_BLD_GRN=$CLR_RST$CLR_BLD$(tput setaf 2) #  green, bold
CLR_BLD_BLU=$CLR_RST$CLR_BLD$(tput setaf 4) #  blue, bold
CLR_BLD_CYA=$CLR_RST$CLR_BLD$(tput setaf 6) #  cyan, bold

# Set defaults
BUILD_TYPE="userdebug"
AOSPA_BUILD_FLAVOR="gapps"
TARGET_DISABLES_GMS=false

function checkExit () {
    EXIT_CODE=$?
    if [ $EXIT_CODE -ne 0 ]; then
        echo "${CLR_BLD_RED}Build failed!${CLR_RST}"
        echo -e ""
        exit $EXIT_CODE
    fi
}

# Output usage help
function showHelpAndExit {
        echo -e "${CLR_BLD_BLU}Usage: $0 <device> [options]${CLR_RST}"
        echo -e ""
        echo -e "${CLR_BLD_BLU}Options:${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -h, --help            Display this help message${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -c, --clean           Wipe the tree before building${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -i, --installclean    Dirty build - Use 'installclean'${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -r, --repo-sync       Sync before building${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -v, --variant         AOSPA variant - Can be alpha, beta or stable${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -t, --build-type      Specify build type${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -j, --jobs            Specify jobs/threads to use${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -m, --module          Build a specific module${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -s, --sign-keys       Specify path to sign key mappings${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -p, --pwfile          Specify path to sign key password file${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -b, --backup-unsigned Store a copy of unsigned package along with signed${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -d, --delta           Generate a delta ota from the specified target_files zip${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -z, --imgzip          Generate fastboot flashable image zip from signed target_files${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -n, --version         Specify build minor version (number)${CLR_RST}"
        echo -e "${CLR_BLD_BLU}  -l, --vanilla         Disable GMS for this build${CLR_RST}"
        exit 1
}

# Setup getopt.
long_opts="help,clean,installclean,repo-sync,variant:,build-type:,jobs:,module:,sign-keys:,pwfile:,backup-unsigned,delta:,imgzip,version:,disable-gms"
getopt_cmd=$(getopt -o hcirv:t:j:m:s:p:bd:zn:l --long "$long_opts" \
            -n $(basename $0) -- "$@") || \
            { echo -e "${CLR_BLD_RED}\nError: Getopt failed. Extra args\n${CLR_RST}"; showHelpAndExit; exit 1;}

eval set -- "$getopt_cmd"

while true; do
    case "$1" in
        -h|--help|h|help) showHelpAndExit;;
        -c|--clean|c|clean) FLAG_CLEAN_BUILD=y;;
        -i|--installclean|i|installclean) FLAG_INSTALLCLEAN_BUILD=y;;
        -r|--repo-sync|r|repo-sync) FLAG_SYNC=y;;
        -v|--variant|v|variant) AOSPA_VARIANT="$2"; shift;;
        -t|--build-type|t|build-type) BUILD_TYPE="$2"; shift;;
        -j|--jobs|j|jobs) JOBS="$2"; shift;;
        -m|--module|m|module) MODULES+=("$2"); echo $2; shift;;
        -s|--sign-keys|s|sign-keys) KEY_MAPPINGS="$2"; shift;;
        -p|--pwfile|p|pwfile) PWFILE="$2"; shift;;
        -b|--backup-unsigned|b|backup-unsigned) FLAG_BACKUP_UNSIGNED=y;;
        -d|--delta|d|delta) DELTA_TARGET_FILES="$2"; shift;;
        -z|--imgzip|img|imgzip) FLAG_IMG_ZIP=y;;
        -n|--version|n|version) AOSPA_USER_VERSION="$2"; shift;;
        -l|--vanilla|l|vanilla)
    TARGET_DISABLES_GMS=true
    AOSPA_BUILD_FLAVOR="vanilla"
    ;;
        --) shift; break;;
    esac
    shift
done

# Mandatory argument
if [ $# -eq 0 ]; then
    echo -e "${CLR_BLD_RED}Error: No device specified${CLR_RST}"
    showHelpAndExit
fi
export DEVICE="$1"; shift

# Set build flavor
if [ "$AOSPA_BUILD_FLAVOR" = "vanilla" ]; then
    export TARGET_DISABLES_GMS=true
else
    export TARGET_DISABLES_GMS=false
fi

# Make sure we are running on 64-bit before carrying on with anything
ARCH=$(uname -m | sed 's/x86_//;s/i[3-6]86/32/')
if [ "$ARCH" != "64" ]; then
        echo -e "${CLR_BLD_RED}error: unsupported arch (expected: 64, found: $ARCH)${CLR_RST}"
        exit 1
fi

# Set up paths
cd $(dirname $0)
DIR_ROOT=$(pwd)

# Make sure everything looks sane so far
if [ ! -d "$DIR_ROOT/vendor/aospa" ]; then
        echo -e "${CLR_BLD_RED}error: insane root directory ($DIR_ROOT)${CLR_RST}"
        exit 1
fi

# Verify a keys directory against the pinned Arcvelle release certificate.
function checkReleaseKeys {
        local keys_dir="$1"
        local fingerprint

        if [ -z "$ARCVELLE_RELEASE_CERT_SHA256" ]; then
                echo -e "${CLR_BLD_RED}error: pinned Arcvelle release fingerprint is missing${CLR_RST}"
                return 1
        fi
        if [ ! -f "$keys_dir/releasekey.x509.pem" ] || [ ! -f "$keys_dir/releasekey.pk8" ]; then
                echo -e "${CLR_BLD_RED}error: release keys not found in $keys_dir${CLR_RST}"
                return 1
        fi

        fingerprint="$(openssl x509 -in "$keys_dir/releasekey.x509.pem" -noout -fingerprint -sha256 2>/dev/null | sed 's/^.*=//' | tr '[:lower:]' '[:upper:]')"
        if [ "$fingerprint" != "$ARCVELLE_RELEASE_CERT_SHA256" ]; then
                echo -e "${CLR_BLD_CYA}warning: keys in $keys_dir do not match the Arcvelle release key, building as unofficial${CLR_RST}"
        fi
        return 0
}

# Publish an OTA only after verifying its signature with the pinned key.
function createVerifiedOta () (
    local target_files="$1"
    local output="$2"
    shift 2

    local staging_dir
    staging_dir="$(mktemp -d -- "$(dirname -- "$output")/.arcvelle-ota.XXXXXXXX")" || exit 1
    trap 'rm -rf -- "$staging_dir"' EXIT
    local staged_ota="$staging_dir/$(basename -- "$output")"

    ota_from_target_files -k "$SIGNING_KEYS_DIR/releasekey" --block "$@" \
        "$target_files" "$staged_ota" || exit $?
    check_ota_package_signature "$SIGNING_KEYS_DIR/releasekey.x509.pem" "$staged_ota" || exit $?
    mv -f -- "$staged_ota" "$output"
)

ARCVELLE_RELEASE_CERT_SHA256="$(cat "$DIR_ROOT/vendor/aospa/target/product/arcvelle-release-key.sha256" 2>/dev/null)"

# Use explicitly supplied signing keys for the build itself, so the
# release variant is detected. In-tree keys are detected by version.mk.
if [ -n "$KEY_MAPPINGS" ]; then
        if [ ! -d "$KEY_MAPPINGS" ]; then
                echo -e "${CLR_BLD_RED}error: signing keys directory not found ($KEY_MAPPINGS)${CLR_RST}"
                exit 1
        fi
        SIGNING_KEYS_DIR="$(readlink -f "$KEY_MAPPINGS")"
        checkReleaseKeys "$SIGNING_KEYS_DIR" || exit 1
        ANDROID_CERTS_DIR="$SIGNING_KEYS_DIR"
        export ANDROID_CERTS_DIR
elif [ -f "$DIR_ROOT/vendor/arcvelle-priv/keys/releasekey.x509.pem" ]; then
        SIGNING_KEYS_DIR="$(readlink -f "$DIR_ROOT/vendor/arcvelle-priv/keys")"
        checkReleaseKeys "$SIGNING_KEYS_DIR" || exit 1
        # Keep ANDROID_CERTS_DIR unset so version.mk loads in-tree keys.mk.
        unset ANDROID_CERTS_DIR
        KEY_MAPPINGS="$SIGNING_KEYS_DIR"
fi

# Setup AOSPA variant if specified
if [ $AOSPA_VARIANT ]; then
    AOSPA_VARIANT=`echo $AOSPA_VARIANT |  tr "[:upper:]" "[:lower:]"`
    if [ "${AOSPA_VARIANT}" = "stable" ]; then
        export AOSPA_BUILDTYPE=STABLE
    elif [ "${AOSPA_VARIANT}" = "beta" ]; then
        export AOSPA_BUILDTYPE=BETA
    elif [ "${AOSPA_VARIANT}" = "alpha" ]; then
        export AOSPA_BUILDTYPE=ALPHA
    else
        echo -e "${CLR_BLD_RED} Unknown AOSPA variant - use alpha, beta or stable${CLR_RST}"
        exit 1
    fi
fi

# Setup AOSPA version if specified
if [ $AOSPA_USER_VERSION ]; then
    # Check if it is a number
    if [[ $AOSPA_USER_VERSION =~ ^[0-9]{1,3}(\.[0-9]{1,2})?(\.[0-9]{1,2})?$ ]]; then
        export AOSPA_BUILDVERSION=$AOSPA_USER_VERSION
    else
        echo -e "${CLR_BLD_RED}Invalid AOSPA version - use any non-negative number${CLR_RST}"
        exit 1
    fi
fi

# Initializationizing!
echo -e "${CLR_BLD_BLU}Setting up the environment${CLR_RST}"
echo -e ""
. build/envsetup.sh
echo -e ""

# Use the thread count specified by user
CMD=""
if [ $JOBS ]; then
  CMD+="-j$JOBS"
fi

# Pick the default thread count (allow overrides from the environment)
if [ -z "$JOBS" ]; then
        if [ "$(uname -s)" = 'Darwin' ]; then
                JOBS=$(sysctl -n machdep.cpu.core_count)
        else
                JOBS=$(cat /proc/cpuinfo | grep '^processor' | wc -l)
        fi
fi

# Grab the build version
AOSPA_DISPLAY_VERSION="$(cat $DIR_ROOT/vendor/aospa/target/product/version.mk | grep 'AOSPA_MAJOR_VERSION := *' | sed 's/.*= //')"
if [ $AOSPA_BUILDVERSION ]; then
    AOSPA_DISPLAY_VERSION+="$AOSPA_BUILDVERSION"
fi

# Prep for a clean build, if requested so
if [ "$FLAG_CLEAN_BUILD" = 'y' ]; then
        echo -e "${CLR_BLD_BLU}Cleaning output files left from old builds${CLR_RST}"
        echo -e ""
        m clobber "$CMD"
        [ -d "$DIR_ROOT/kernel_platform/out/" ] && rm -r "$DIR_ROOT/kernel_platform/out/"
fi

# Sync up, if asked to
if [ "$FLAG_SYNC" = 'y' ]; then
        echo -e "${CLR_BLD_BLU}Downloading the latest source files${CLR_RST}"
        echo -e ""
        repo sync -j"$JOBS" -c --current-branch --no-tags
fi

# Check the starting time (of the real build process)
TIME_START=$(date +%s.%N)

# Friendly logging to tell the user everything is working fine is always nice
echo -e "${CLR_BLD_GRN}Building AOSPA $AOSPA_DISPLAY_VERSION for $DEVICE${CLR_RST}"
echo -e "${CLR_GRN}Start time: $(date)${CLR_RST}"
echo -e ""

# Lunch-time!
echo -e "${CLR_BLD_BLU}Lunching $DEVICE${CLR_RST} ${CLR_CYA}(Including dependencies sync)${CLR_RST}"
if [ "$AOSPA_BUILD_FLAVOR" = "vanilla" ]; then
export TARGET_DISABLES_GMS=true
else
    export TARGET_DISABLES_GMS=false
fi

echo -e "${CLR_CYA}Build flavor: ${AOSPA_BUILD_FLAVOR}${CLR_RST}"
echo -e ""
lunch "aospa_$DEVICE-$BUILD_TYPE"
AOSPA_VERSION="$(get_build_var AOSPA_VERSION)-$AOSPA_BUILD_FLAVOR"
TARGET_KERNEL_OUT="$DIR_ROOT/$(get_build_var KERNEL_PREBUILT_DIR)"
TARGET_KERNEL_VERSION="$(get_build_var TARGET_KERNEL_VERSION)"
checkExit
echo -e ""

# Perform installclean, if requested so
if [ "$FLAG_INSTALLCLEAN_BUILD" = 'y' ]; then
	echo -e "${CLR_BLD_BLU}Cleaning compiled image files left from old builds${CLR_RST}"
	echo -e ""
	m installclean "$CMD"
fi

# Build away!
echo -e "${CLR_BLD_BLU}Starting compilation${CLR_RST}"
echo -e ""

# Build kernel platform if it exists and the kernel version is supported
if [ -d "$DIR_ROOT/kernel_platform/" ] && (
   [ "${TARGET_KERNEL_VERSION}" != "4.4" ] &&
   [ "${TARGET_KERNEL_VERSION}" != "4.9" ] &&
   [ "${TARGET_KERNEL_VERSION}" != "4.14" ] &&
   [ "${TARGET_KERNEL_VERSION}" != "4.19" ] &&
   [ "${TARGET_KERNEL_VERSION}" != "5.4" ] ); then

    EXTRA_KERNEL_FLAGS=""
    if [ "${BUILD_TYPE}" = "user" ]; then
        EXTRA_KERNEL_FLAGS+=' LTO="full"'
    fi
    if [ "${BUILD_TYPE}" != "user" ]; then
        EXTRA_KERNEL_FLAGS+=' LZ4_RAMDISK_COMPRESS_ARGS="--fast" LTO="thin"'
    fi
    if [ "${FLAG_CLEAN_BUILD}" = 'y' ] || [ "${FLAG_INSTALLCLEAN_BUILD}" = 'y' ]; then
        EXTRA_KERNEL_FLAGS+=' RECOMPILE_KERNEL=1'
        [ -d "${TARGET_KERNEL_OUT}" ] && rm -r "${TARGET_KERNEL_OUT}"
    fi
    eval "${EXTRA_KERNEL_FLAGS}" ANDROID_KERNEL_OUT="${TARGET_KERNEL_OUT}" KERNEL_VARIANT=gki ./kernel_platform/build/android/prepare_vendor.sh
fi

# Build a specific module(s)
if [ "${MODULES}" ]; then
    m ${MODULES[@]} "$CMD"
    checkExit

# Build signed rom package if specified
elif [ "${KEY_MAPPINGS}" ]; then
    # Set sign key password file if specified
    if [ "${PWFILE}" ]; then
        export ANDROID_PW_FILE=$PWFILE
    fi

    # Make target-files-package
    m otatools target-files-package check_ota_package_signature delta_generator "$CMD"

    checkExit

    echo -e "${CLR_BLD_BLU}Signing target files apks${CLR_RST}"
    signed_target_files="ArcvelleOS-$AOSPA_VERSION-signed-target_files.zip"
    sign_target_files_apks -o -d "$SIGNING_KEYS_DIR" \
        "$OUT/obj/PACKAGING/target_files_intermediates/aospa_$DEVICE-target_files.zip" \
        "$signed_target_files"

    checkExit

    echo -e "${CLR_BLD_BLU}Generating signed install package${CLR_RST}"
    createVerifiedOta "$signed_target_files" "ArcvelleOS-$AOSPA_VERSION.zip" ${INCREMENTAL}

    checkExit

    if [ "$DELTA_TARGET_FILES" ]; then
        # die if base target doesn't exist
        if [ ! -f "$DELTA_TARGET_FILES" ]; then
                echo -e "${CLR_BLD_RED}Delta error: base target files don't exist ($DELTA_TARGET_FILES)${CLR_RST}"
                exit 1
        fi
        createVerifiedOta "$signed_target_files" "ArcvelleOS-$AOSPA_VERSION-delta.zip" \
            --incremental_from "$DELTA_TARGET_FILES"
        checkExit
    fi

    if [ "$FLAG_IMG_ZIP" = 'y' ]; then
        echo -e "${CLR_BLD_BLU}Generating signed fastboot package${CLR_RST}"
        img_from_target_files \
            "$signed_target_files" \
            ArcvelleOS-$AOSPA_VERSION-image.zip
        checkExit
    fi
# Build rom package
elif [ "$FLAG_IMG_ZIP" = 'y' ]; then
    m otatools target-files-package "$CMD"

    checkExit

    echo -e "${CLR_BLD_BLU}Generating install package${CLR_RST}"
    ota_from_target_files \
        "$OUT"/obj/PACKAGING/target_files_intermediates/aospa_$DEVICE-target_files.zip \
        ArcvelleOS-$AOSPA_VERSION.zip

    checkExit

    echo -e "${CLR_BLD_BLU}Generating fastboot package${CLR_RST}"
    img_from_target_files \
        "$OUT"/obj/PACKAGING/target_files_intermediates/aospa_$DEVICE-target_files.zip \
        ArcvelleOS-$AOSPA_VERSION-image.zip

    checkExit

else
    m otapackage "$CMD"

    checkExit

    cp -f $OUT/aospa_$DEVICE-ota.zip $OUT/ArcvelleOS-$AOSPA_VERSION.zip
    echo "Package Complete: $OUT/ArcvelleOS-$AOSPA_VERSION.zip"
fi
echo -e ""

# Check the finishing time
TIME_END=$(date +%s.%N)

# Log those times at the end as a fun fact of the day
echo -e "${CLR_BLD_GRN}Total time elapsed:${CLR_RST} ${CLR_GRN}$(echo "($TIME_END - $TIME_START) / 60" | bc) minutes ($(echo "$TIME_END - $TIME_START" | bc) seconds)${CLR_RST}"
echo -e ""

exit 0
