#!/usr/bin/env bash
set -euo pipefail

output=${1:?Specify a new output directory}
[[ "$output" == /* ]] || output="$PWD/$output"
if [[ -e "$output" || -L "$output" ]]; then
    printf 'The output path already exists: %s\n' "$output" >&2
    exit 1
fi

cd "$(git rev-parse --show-toplevel)"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/plotlysupply-pages.XXXXXX")
release="$scratch/release"
site="$scratch/site"
mkdir "$site"

cleanup() {
    if [[ -d "$release" ]]; then
        git worktree remove --force "$release"
    fi
    rm -r "$scratch"
}
trap cleanup EXIT

build_docs() (
    cd "$1"
    project=$2
    mkdir "$project"
    cp docs/Project.toml "$project/Project.toml"
    JULIA_PKG_PRECOMPILE_AUTO=0 julia --color=yes --project="$project" -e 'using Pkg; Pkg.develop(path=pwd()); Pkg.instantiate()'
    # The archived 2.0.0 build still calls deploydocs. Without this variable
    # Documenter builds locally and leaves publication to the Pages workflow.
    env -u GITHUB_REPOSITORY julia --color=yes --startup-file=no --compiled-modules=existing --pkgimages=existing --project="$project" docs/make.jl
)

build_docs "$PWD" "$scratch/main-env"
cp -R docs/build "$site/dev"
tags=$(git tag --merged HEAD --list 'v*' --sort=version:refname)
while IFS= read -r tag; do
    # Versioned documentation began with 2.0.0.
    [[ "$tag" =~ ^v([2-9]|[1-9][0-9]+)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || continue
    source=$tag
    if [[ "$tag" == v2.0.0 ]]; then
        # Keep the 2.0.0 presets and Results demo added after the release tag.
        source=0ca7bb7c045165f96282d261310fc5f66c302bf8
        git merge-base --is-ancestor "$source" HEAD
    fi
    git worktree add --detach "$release" "$source"
    if [[ "$tag" == v2.0.0 ]]; then
        # Add the comparison to the released manual using only its docs patch.
        comparison=d85f0c8fbf98e942634969392ca24b6982e57d7b
        git merge-base --is-ancestor "$comparison" HEAD
        git show --format= --binary "$comparison" -- docs/src | git -C "$release" apply
    fi
    build_docs "$release" "$scratch/$tag-env"
    mv "$release/docs/build" "$site/$tag"
    git worktree remove --force "$release"
done <<< "$tags"

julia --color=yes --startup-file=no --compiled-modules=existing --pkgimages=existing --project="$scratch/main-env" docs/stage_pages.jl "$site"
mv "$site" "$output"
