# Changelog

## 1.1 (4 December 2026)

Linux 1.1, Mac 1.1. The Windows version hasn't changed.

**New**
- Linux version, which uses the same encrypted folders as the Windows and Mac versions.

**Changed**
- The Mac and Linux versions share their sync code.
- Mac: after you change a folder's password, its sync starts fresh.

## 1.0 (4 December 2026)

Windows 1.4.12 build 524, Mac 1.0.

**New**
- Mac version, which uses the same encrypted folders as the Windows version.

**Fixed (Windows)**
- If an encrypted file was damaged or only half downloaded, the original file could be deleted or overwritten. Files are now decrypted separately and checked first.
- A file that isn't encrypted, inside a folder with a hidden name, got the name of that folder.

**Changed**
- Sorted the project into `windows`, `macos`, `shared` and `docs`.
- Removed the old build files (NAnt, Azure, TortoiseGit and Coverity). GitHub now builds and tests everything.
- Removed repeated code from the Windows sync and settings code.

**Updated**
- All changes from the original CryptSync up to 1.4.12.
