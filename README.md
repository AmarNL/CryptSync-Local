# CryptSync Local

Keeps an encrypted copy of a folder in sync. You work in your normal folder, and the encrypted copy can safely go in cloud storage such as OneDrive, Dropbox or Google Drive. It works on Windows and Mac, and both can use the same encrypted folder.

> This is a copy of [CryptSync](https://github.com/stefankueng/CryptSync) by Stefan Küng, under the [GPL-3.0 license](LICENSE). The Mac version, the folder layout and the changes in [CHANGELOG.md](CHANGELOG.md) were added here.

## What you need

| | Windows | Mac |
|---|---|---|
| System | Windows 10 or 11 | macOS 14 or newer, Apple Silicon |
| Encryption | 7-Zip (AES-256) or GnuPG | 7-Zip (AES-256) |

To share an encrypted folder between Windows and Mac, choose the same password, file names and file type on both. Use 7-Zip encryption, because the Mac version can't open GnuPG files.

**Remember your password.** Nobody can open the encrypted files without it.

## Good to know

- Hiding file names keeps them from being read at a glance, but it's much weaker than the encryption of the files themselves.
- The Mac version moves deleted files to the Trash. If many files are suddenly missing, it stops and asks first.
- The Mac version doesn't sync links, empty folders or file permissions.
- The installers aren't signed, so Windows and macOS show a warning the first time.

## Folders

| Folder | What's in it |
|---|---|
| `windows` | The Windows program and its installers |
| `macos` | The Mac app |
| `shared` | 7-Zip and other code that both use |
| `docs` | How it works, and the original artwork |

## Build it yourself

**Mac:** install Apple's Command Line Tools, then run `macos/build.sh`. The installer appears in `releases/macos`.

**Windows:** you need Visual Studio 2022 with C++ and ATL. The steps are in [.github/workflows/build.yml](.github/workflows/build.yml), which GitHub also uses to build both versions.
