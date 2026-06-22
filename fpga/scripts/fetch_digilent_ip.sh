#!/usr/bin/env bash
# Клонирует Digilent IP (rgb2dvi, axi_dynclk) в fpga/ip/repo
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${ROOT}/ip/repo"
mkdir -p "${REPO}"

clone_or_update() {
    local url="$1"
    local dest="$2"
    if [[ -d "${dest}/.git" ]]; then
        git -C "${dest}" pull --ff-only
    else
        git clone --depth 1 "${url}" "${dest}"
    fi
}

clone_or_update https://github.com/Digilent/vivado-library.git "${REPO}/vivado-library"

echo "Digilent IP: ${REPO}/vivado-library/ip/rgb2dvi"
echo "           ${REPO}/vivado-library/ip/axi_dynclk"
echo "Добавьте репозиторий в Vivado: Tools -> Settings -> IP -> Repository"
