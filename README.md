# CryptSync Local

Keeps an encrypted copy of a folder in sync. You work in your normal folder, and the encrypted copy can safely go in cloud storage such as OneDrive, Dropbox or Google Drive. It works on Windows, Mac and Linux, and they can all use the same encrypted folder.

> This is a copy of [CryptSync](https://github.com/stefankueng/CryptSync) by Stefan Küng, under the [GPL-3.0 license](LICENSE). The Mac and Linux versions, the folder layout and the changes in [CHANGELOG.md](CHANGELOG.md) were added here.

## What you need

| | Windows | Mac | Linux |
|---|---|---|---|
| System | Windows 10 or 11 | macOS 14 or newer, Apple Silicon | Ubuntu 22.04, Debian 12 or newer, Intel/AMD or ARM |
| Encryption | 7-Zip (AES-256) or GnuPG | 7-Zip (AES-256) | 7-Zip (AES-256) |

To share an encrypted folder between computers, choose the same password, file names and file type on each. Use 7-Zip encryption, because the Mac and Linux versions can't open GnuPG files.

**Remember your password.** Nobody can open the encrypted files without it.

## Linux

Install the `.deb` file, then open CryptSync Local from your apps. On a server, use it in a terminal: `cryptsync-local help` shows how. On other Linux systems, unpack the `.tar.gz` file in `/`. The window needs Python 3 with GTK 3.

## Good to know

- Hiding file names keeps them from being read at a glance, but it's much weaker than the encryption of the files themselves.
- The Mac and Linux versions move deleted files to the Trash. If many files are suddenly missing, they stop and ask first.
- On Linux, your passwords are saved in a file that only your account can read. The file isn't encrypted.
- If two files on Linux have the same name apart from capital letters, only one of them is synced.
- The Mac and Linux versions don't sync links, empty folders or file permissions.
- The installers aren't signed, so Windows and macOS show a warning the first time.

## Folders

| Folder | What's in it |
|---|---|
| `windows` | The Windows program and its installers |
| `macos` | The Mac app |
| `linux` | The Linux program and its window |
| `shared` | 7-Zip, and the sync code that the Mac and Linux versions use |
| `docs` | How it works, and the original artwork |

## Build it yourself

**Mac:** install Apple's Command Line Tools, then run `macos/build.sh`. The installer appears in `releases/macos`.

**Linux:** install Swift, clang and make, then run `linux/build.sh`. The packages appear in `releases/linux`.

**Windows:** you need Visual Studio 2022 with C++ and ATL. The steps are in [.github/workflows/build.yml](.github/workflows/build.yml), which GitHub also uses to build all versions.
