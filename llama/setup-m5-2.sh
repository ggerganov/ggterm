#!/bin/bash

set -e

BASE_DIR=${BASE_DIR:-$(cd "$(dirname "$0")" && pwd)}
MACHINE='m5-2'
LLAMA_REF=master
GGMCP_REF=gg/deepseek-v4.1-flash-1214-1
source "$BASE_DIR/common.sh"
parse_args "$@"

setup_repo https://github.com/ggml-org/llama.cpp "$LLAMA_REF" 1
setup_repo https://github.com/ggerganov/ggmcp "$GGMCP_REF" 1

echo "[+] Done"
