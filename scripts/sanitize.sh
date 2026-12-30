#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/local
clang -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all \
  -I Sources/KeyboardHID/include Sources/KeyboardHID/MK870.c Tests/HIDMemory.c \
  -framework CoreFoundation -framework Carbon -framework IOKit -o .build/local/encoder-sanitized
.build/local/encoder-sanitized
clang -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all \
  -I Sources/KeyboardHID/include Tests/HIDProtection.c \
  -framework CoreFoundation -framework Carbon -framework IOKit -o .build/local/protection-sanitized
.build/local/protection-sanitized
