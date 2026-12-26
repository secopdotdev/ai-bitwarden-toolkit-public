#!/usr/bin/env -S bash -p
# Throwaway driver: runs the shell snippet in $1 with lib/bw-common.sh loaded. Usage: tests/drv.sh 'bwc_get_item dummy-api; echo $BWC_ITEM_ID'
set +x
set -euo pipefail
umask 077
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib/bw-common.sh"
bwc_init
eval "$1"
