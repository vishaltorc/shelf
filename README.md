# ClipShelf

ClipShelf keeps a searchable, local history of the text, images and video files you copy. A video is kept as a still and a link to the file, not a second copy of the video. The **Screenshots** tab keeps a copy of the last 20 screenshots your Mac saves, apart from the clipboard history, so they stay after you tidy the originals away. macOS asks once for access to the folder your screenshots are saved in. Press **⇧⌘C** or use the **Clips** menu to open its search panel above your current app. Select an item and press **Return** to copy it. **⌥Return** pastes it into the previous app when you grant Accessibility permission.

## Install and update

Download **ClipShelf.zip** from this repository’s Releases page. Unzip it and move ClipShelf to Applications. Release builds require macOS 14 or later and support Apple silicon and Intel Macs.

Use **Clips → Check for Updates…** to check the official repository. If an update is available, open the release, download the new ZIP, quit ClipShelf, and replace the old app with the new one. Your clipboard history lives in your Library, outside the app bundle.

When the maintainer has configured Developer ID and Apple notarization, the workflow signs and notarizes the download. Otherwise, Gatekeeper may block it. You can build locally from the release’s source.

## Build locally

Run this from a checkout with Apple’s macOS Swift command-line tools installed.

```sh
./build.sh
```

Open **ClipShelf.app** from `~/Applications` in Finder. Local builds have a menu item to rebuild from the folder they were built from. A build made with `CLIPSHELF_RELEASE_REPOSITORY=OWNER/REPO ./build.sh` checks that public repository for releases.

## Publish on your GitHub account

Run these commands in Terminal from the project folder. The script creates a **public** `clipshelf` repository, pushes `main`, enables GitHub Pages with GitHub Actions, and pushes the version tag. Pass a different repository name as an argument if needed.

```sh
gh auth login --hostname github.com --git-protocol https --web --scopes workflow
./publish.sh
```

Open the repository’s **Actions** tab to track the release. The workflow publishes the macOS build, then deploys the site with a copy of the release ZIP for the Download button. The script prints the website and release links.

For later versions, update `CFBundleShortVersionString` to a new three-part version and increment `CFBundleVersion` in `Info.plist`. Commit and push to `main`, then push a matching tag, such as `v1.2.1`. The build workflow creates a new release and attaches a universal `ClipShelf.zip`. Website changes on `main` deploy independently.

### Optional Developer ID and notarization

To have GitHub Actions produce a notarized download, add the following repository Actions secrets. Keep the private certificate and its password outside git.

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_BASE64` | Base64-encoded Developer ID Application certificate and private key in a password-protected PKCS#12 file |
| `MACOS_CERTIFICATE_PASSWORD` | PKCS#12 export password |
| `MACOS_SIGNING_IDENTITY` | Exact Developer ID Application identity name |
| `MACOS_NOTARY_APPLE_ID` | Apple Account used for notarization |
| `MACOS_NOTARY_TEAM_ID` | Apple Developer team ID |
| `MACOS_NOTARY_APP_PASSWORD` | App-specific Apple Account password for notarytool |

[Apple’s notarization documentation](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)
