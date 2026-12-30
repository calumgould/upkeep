#!/bin/sh
set -eu
cd "$SRCROOT/.."

resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Maintenance"
setup="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Setup"
for path in Engine Engine/dist Engine/dist/index.mjs Engine/dist/workspace.mjs \
    Engine/container Engine/container/Containerfile "$resources" "$setup" "$setup/Containerfile"; do
    if [ -L "$path" ]; then
        echo "error: Use a local path, not a symbolic link: $path" >&2
        exit 1
    fi
done

links=$(find Engine/src -type l -print)
if [ -n "$links" ]; then
    echo "error: Linked engine source: $links" >&2
    exit 1
fi

read -r version < .nvmrc
major=${version%%.*}
PATH="/opt/homebrew/opt/node@$major/bin:/usr/local/opt/node@$major/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH="$HOME/.nvm/versions/node/v$version/bin:$PATH"
cd Engine
corepack yarn build

mkdir -p "$resources" "$setup"
install -m 644 container/Containerfile "$setup/Containerfile"
extra=$(find "$resources" -mindepth 1 ! -name index.mjs ! -name workspace.mjs -print)
if [ -n "$extra" ]; then
    echo "error: Unexpected engine files. Choose Product > Clean Build Folder and rebuild." >&2
    exit 1
fi

for file in index.mjs workspace.mjs; do
    if [ ! -f "dist/$file" ] || [ -L "dist/$file" ] || [ -L "$resources/$file" ]; then
        echo "error: Missing or linked engine output: $file" >&2
        exit 1
    fi

    install -m 644 "dist/$file" "$resources/"
done
