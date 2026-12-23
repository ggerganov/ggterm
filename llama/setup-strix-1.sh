#!/bin/bash

set -e

BASE_DIR=${BASE_DIR:-$(cd "$(dirname "$0")" && pwd)}
MACHINE='strix-1'
LLAMA_REF=master
GGMCP_REF=gg/deepseek-v4.1-flash-1214-1
source "$BASE_DIR/common.sh"
parse_args "$@"

setup_repo https://github.com/ggml-org/llama.cpp "$LLAMA_REF" 1 -DGGML_VULKAN=ON -DGGML_RPC=ON
setup_repo https://github.com/ggerganov/ggmcp "$GGMCP_REF" 1

echo "[+] Done"
