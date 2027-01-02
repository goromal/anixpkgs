#!/bin/bash

set -eo pipefail

pkgstypes=("$@")

SOURCE="${BASH_SOURCE[0]}"
while [ -h "$SOURCE" ]; do
DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )"
SOURCE="$(readlink "$SOURCE")"
[[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
DIR="$( cd -P "$( dirname "$SOURCE" )" && pwd )"
cd "$DIR/.."

echo "Building ${pkgstypes[*]} packages..."

python3 scripts/ci_build.py "${pkgstypes[@]}"
