#!/bin/bash
set -eu
cd "$(dirname "$0")"
export SDK="$(xcrun --show-sdk-path)" CC="$(xcrun -f clang)" LD="$(xcrun -f ld)"
python3 build.py build
codesign --verify --strict build/UniasNU.app
