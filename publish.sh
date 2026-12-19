#!/bin/zsh
set -eu
cd "${0:A:h}"

# Publish the first release and website from a signed-in GitHub CLI session.
gh auth status --hostname github.com
owner="$(gh api user --jq .login)"
account_id="$(gh api user --jq .id)"
name="${1:-clipshelf}"
if [[ ! "$name" =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' ]]; then
    print -u2 'Use a GitHub repository name, such as clipshelf.'
    exit 1
fi
repo="$owner/$name"
url="https://github.com/$repo"
if [[ ! -d .git ]]; then
    git init --initial-branch=main
fi
if [[ "$(git branch --show-current)" != main ]]; then
    print -u2 'Run initial publishing from the main branch.'
    exit 1
fi
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v$version"

if ! git rev-parse --verify --quiet HEAD >/dev/null; then
    git add -- .gitignore .github docs ClipShelf.swift ShelfView.swift Info.plist build.sh publish.sh README.md
    git -c user.name="$owner" -c user.email="$account_id+$owner@users.noreply.github.com" \
        commit -m "Prepare ClipShelf for GitHub distribution"
fi
if [[ -n "$(git status --porcelain)" ]]; then
    print -u2 'Commit your changes to main before publishing.'
    exit 1
fi

gh auth setup-git --hostname github.com
if origin="$(git remote get-url origin 2>/dev/null)"; then
    if [[ "$origin" != "$url" && "$origin" != "$url.git" && "$origin" != "git@github.com:$repo.git" ]]; then
        print -u2 "The configured origin points to another repository: $origin"
        exit 1
    fi
    git push --set-upstream origin main
else
    gh repo create "$repo" --public --source=. --remote=origin --push \
        --description "Local clipboard history for macOS"
fi

if ! gh api "repos/$repo/pages" --silent; then
    gh api --method POST "repos/$repo/pages" -f build_type=workflow \
        -f 'source[branch]=main' -f 'source[path]=/docs' --silent
fi
if ! git rev-parse --verify --quiet "refs/tags/$tag" >/dev/null; then
    git tag "$tag"
fi
git push origin "refs/tags/$tag"
published="$(gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft 2>/dev/null || true)"
if [[ "$published" == false ]]; then
    gh workflow run pages.yml --repo "$repo" --ref main
fi
printf '\nRepository  %s\nWebsite     %s\nReleases    %s/releases\n' \
    "$url" "$(gh api "repos/$repo/pages" --jq .html_url)" "$url"
