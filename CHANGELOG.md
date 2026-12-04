# Changelog

## Not released yet

**New**
- Mac version 1.0, which uses the same encrypted folders as the Windows version.

**Fixed (Windows)**
- If an encrypted file was damaged or only half downloaded, the original file could be deleted or overwritten. Files are now decrypted separately and checked first.
- A file that isn't encrypted, inside a folder with a hidden name, got the name of that folder.

**Changed**
- Sorted the project into `windows`, `macos`, `shared` and `docs`.
- Removed the old build files (NAnt, Azure, TortoiseGit and Coverity). GitHub now builds and tests everything.
- Removed repeated code from the Windows sync and settings code.

## 1.4.12

- All changes from the original CryptSync up to 1.4.12.
