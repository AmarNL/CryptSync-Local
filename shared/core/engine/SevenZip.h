// Encrypts and decrypts single files as 7-Zip archives, the format CryptSync uses on Windows.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    kSevenZipOK = 0,
    kSevenZipCannotRead,       // the file can't be opened
    kSevenZipCannotWrite,      // the result can't be written
    kSevenZipCannotOpen,       // wrong password, damaged, incomplete or not an archive
    kSevenZipDamaged,          // opened, but the contents fail their check
    kSevenZipNotOneFile,       // the archive doesn't hold exactly one file
    kSevenZipStopped,
} SevenZipResult;

/// `name` and `password` are UTF-16 and end with 0, the same as on Windows.
SevenZipResult SevenZipEncrypt(const char *file, const char *archive, const uint16_t *name, const uint16_t *password, bool compress);
SevenZipResult SevenZipDecrypt(const char *archive, const char *file, const uint16_t *password);

/// Makes running work stop as soon as possible. Set it back to false before starting again.
void SevenZipSetStopped(bool stopped);

/// Only used for hiding file names, the way existing CryptSync folders do it.
void SevenZipMD5(const uint8_t *data, size_t size, uint8_t result[16]);

#ifdef __cplusplus
}
#endif
