# Shelf

Shelf keeps a searchable, local history of the text, images and video files you copy. A video is kept as a still and a link to the file, not a second copy of the video. The **Screenshots** tab keeps a copy of the newest screenshots your Mac saves (20 unless you pick another number from the drop-down on that tab), apart from the clipboard history, so they stay after you tidy the originals away. macOS asks once for access to the folder your screenshots are saved in.

The **Downloads** tab lists the 30 newest files in your Downloads folder. Nothing is copied: select one and press **Return** to put the file on the clipboard, or open it in Finder. The **Socials** tab holds your own profile links, saved once and copied in a click. The **Vault** tab holds passwords and private notes. The vault file is encrypted to a key inside this Mac's Secure Enclave, opens only with Touch ID or your Mac password, and locks again when the panel closes. A copied password is cleared from the clipboard after 90 seconds. Shelf also recognises API keys (Cloudflare, GitHub, OpenAI, Stripe, AWS and others) when you copy them: the key goes into the vault instead of the clipboard history, which keeps only a line saying a key was copied. Open the vault and press **Edit** to name the key and note the project or client it belongs to. The vault itself can't be opened on another Mac. **Shelf → Back Up Vault…** writes a copy locked with a password you choose, and **Restore Vault…** reads it back on any Mac. Keep that file somewhere other than this Mac, and remember the password: there is no way to recover it. Press **⇧⌘C** or use the **Shelf** menu to open its search panel above your current app. Select an item and press **Return** to copy it. **⌥Return** pastes it into the previous app when you grant Accessibility permission.

## Install and update

Download **Shelf.zip** from this repository’s Releases page. Unzip it and move Shelf to Applications. Release builds require macOS 14 or later and support Apple silicon and Intel Macs.

Use **Shelf → Check for Updates…** to check the official repository. If an update is available, open the release, download the new ZIP, quit Shelf, and replace the old app with the new one. Your clipboard history lives in your Library, outside the app bundle.

When the maintainer has configured Developer ID and Apple notarization, the workflow signs and notarizes the download. Otherwise, Gatekeeper may block it. You can build locally from the release’s source.

## Build locally

Run this from a checkout with Apple’s macOS Swift command-line tools installed.

```sh
./build.sh
```

Open **Shelf.app** from `~/Applications` in Finder. Local builds have a menu item to rebuild from the folder they were built from. A build made with `CLIPSHELF_RELEASE_REPOSITORY=OWNER/REPO ./build.sh` checks that public repository for releases.

## Publish on your GitHub account

Run these commands in Terminal from the project folder. The script creates a **public** `shelf` repository, pushes `main`, enables GitHub Pages with GitHub Actions, and pushes the version tag. Pass a different repository name as an argument if needed.

```sh
gh auth login --hostname github.com --git-protocol https --web --scopes workflow
./publish.sh
```

Open the repository’s **Actions** tab to track the release. The workflow publishes the macOS build, then deploys the site with a copy of the release ZIP for the Download button. The script prints the website and release links.

For later versions, update `CFBundleShortVersionString` to a new three-part version and increment `CFBundleVersion` in `Info.plist`. Commit and push to `main`, then push a matching tag, such as `v1.2.1`. The build workflow creates a new release and attaches a universal `Shelf.zip`. Website changes on `main` deploy independently.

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
