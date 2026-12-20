#!/usr/bin/env bash
# Ephemeral Ubuntu x86_64 runner only. Verify release archives before extraction.
set -euo pipefail
cd "${RUNNER_TEMP:?}"
mkdir -p bin
download() {
    curl --fail --show-error --silent --location --retry 2 "https://github.com/$1" -o "$2"
    echo "$3  $2" | sha256sum --check -
}

download ndmitchell/hlint/releases/download/v3.10/hlint-3.10-x86_64-linux.tar.gz hlint.tar.gz \
    ccabc8802a58154699a3583b8dddc5ea2e6d65753a62c45c0e80088ebb16b42b
tar -xzf hlint.tar.gz
echo "$PWD/hlint-3.10" >> "$GITHUB_PATH"

download fourmolu/fourmolu/releases/download/v0.21.1.0/fourmolu-0.21.1.0-linux-x86_64.zip fourmolu.zip \
    8760ac5ab3f266b1f4087fffb76df5ce266c5f8486ee7c573b8efb18700501dd
unzip -j fourmolu.zip '*fourmolu' -d bin

download koalaman/shellcheck/releases/download/v0.12.0/shellcheck-v0.12.0.linux.x86_64.tar.xz shellcheck.tar.xz \
    28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754
tar -xJf shellcheck.tar.xz --strip-components=1 -C bin shellcheck-v0.12.0/shellcheck

download hadolint/hadolint/releases/download/v2.17.0/hadolint-linux-x86_64 bin/hadolint \
    f6b18723466c74b16396a3d9a7018a7822592978a7246ddb6f4e2de1357706b3
download editorconfig-checker/editorconfig-checker/releases/download/v4.1.0/editorconfig-checker-linux-amd64.tar.gz editorconfig.tar.gz \
    2f83e123eaa339172d06548ed726a969d774965b4ddc76cad314959080c2337e
tar -xzf editorconfig.tar.gz -C bin editorconfig-checker
echo "EDITORCONFIG_CHECKER=$PWD/bin/editorconfig-checker" >> "$GITHUB_ENV"
chmod +x bin/*
echo "$PWD/bin" >> "$GITHUB_PATH"
pipx install yamllint==1.38.0
pipx install ruff==0.17.8
pipx install mypy==2.5.0
