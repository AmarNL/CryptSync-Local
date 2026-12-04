#include "stdafx.h"

#include "../src/FolderSync.h"
#include "../../shared/lzma/Wrapper-CPP/C7Zip.h"

#include <filesystem>
#include <fstream>

#pragma warning(disable: 4566) // character represented by ... cannot be represented in the current code page

TEST(NameEncryption, decrypt_old_encryption)
{
    auto decryptedFilename = CFolderSync::GetDecryptedFilename(L"77fd5c174b90a159d0e7b9fa2e.7z", L"password", true, false, true, false);
    EXPECT_EQ(decryptedFilename, L"filename.txt");
}

TEST(NameEncryption, encrypt_old_encryption)
{
    auto decryptedFilename = CFolderSync::GetEncryptedFilename(L"filename.txt", L"password", true, false, true, false);
    EXPECT_EQ(decryptedFilename, L"77fd5c174b90a159d0e7b9fa2e.7z");
}

TEST(NameEncryption, decrypt_new_encryption)
{
    auto decryptedFilename = CFolderSync::GetDecryptedFilename(L"板浜慴殐樕槐湻槺䀮.7z", L"password", true, true, true, false);
    EXPECT_EQ(decryptedFilename, L"filename.txt");
}

TEST(NameEncryption, decrypt_new_encryption2)
{
    auto decryptedFilename = CFolderSync::GetDecryptedFilename(L"板浜慴殐樕槐湻槺䀮.7z", L"password", true, true, true, false);
    EXPECT_EQ(decryptedFilename, L"filename.txt");
}

TEST(NameEncryption, encrypt_new_encryption)
{
    auto encryptedFilename = CFolderSync::GetEncryptedFilename(L"filenam.txt", L"password", true, true, true, false);
    EXPECT_EQ(encryptedFilename, L"板浜慴殐樕榛毛时.7z");
}

TEST(NameEncryption, encrypt_new_encryption2)
{
    auto encryptedFilename = CFolderSync::GetEncryptedFilename(L"filenam.txt", L"password", true, true, true, false);
    EXPECT_EQ(encryptedFilename, L"板浜慴殐樕榛毛时.7z");
}

TEST(NameEncryption, folders)
{
    EXPECT_EQ(CFolderSync::GetEncryptedFilename(L"sub\\filename.txt", L"password", true, false, true, false), L"77e84019\\77fd5c174b90a159d0e7b9fa2e.7z");
    EXPECT_EQ(CFolderSync::GetDecryptedFilename(L"77e84019\\77fd5c174b90a159d0e7b9fa2e.7z", L"password", true, false, true, false), L"sub\\filename.txt");
    // a file that isn't encrypted, inside an encrypted folder
    EXPECT_EQ(CFolderSync::GetDecryptedFilename(L"77e84019\\notes.txt", L"password", true, false, true, false), L"sub\\notes.txt");
}

namespace
{
namespace fs = std::filesystem;

void Write(const fs::path& path, const std::string& text)
{
    fs::create_directories(path.parent_path());
    std::ofstream(path, std::ios::binary) << text;
}

std::string Read(const fs::path& path)
{
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), {}};
}

/// An empty folder that is removed after the test.
struct TestFolder
{
    fs::path path = fs::temp_directory_path() / (L"cryptsync-tests-" + std::to_wstring(GetCurrentProcessId()));
    TestFolder() { fs::create_directories(path); }
    ~TestFolder()
    {
        std::error_code ec;
        fs::remove_all(path, ec);
    }
};

/// The folder with files that the Mac and Windows versions exchange.
fs::path SharedFiles()
{
    wchar_t buf[1024] = {};
    GetEnvironmentVariable(L"TEST_FILES", buf, 1024);
    return buf;
}

int Sync(const fs::path& folder)
{
    PairVector pairs;
    pairs.push_back(PairData(true, (folder / L"plain").wstring(), (folder / L"crypt").wstring(), L"password", L"", L"", L"", 100, false, false, BothWays, false, false, false, true, false));
    CFolderSync sync;
    return sync.SyncFoldersWait(pairs);
}
} // namespace

TEST(Mac, read_file_made_on_mac)
{
    if (SharedFiles().empty())
        return; // only runs on GitHub
    TestFolder folder;
    C7Zip      zip;
    zip.SetPassword(L"pässword €");
    zip.SetArchivePath((SharedFiles() / L"made-on-mac.cryptsync").wstring());
    zip.SetCompressionFormat(CompressionFormat::SevenZip, 9);
    ASSERT_TRUE(zip.Extract(folder.path.wstring()));
    EXPECT_EQ(Read(folder.path / L"été.txt"), "Made on a Mac");
}

TEST(Mac, make_file_for_mac)
{
    if (SharedFiles().empty())
        return; // only runs on GitHub
    TestFolder folder;
    Write(folder.path / L"été.txt", "Made on Windows");
    C7Zip zip;
    zip.SetPassword(L"pässword €");
    zip.SetArchivePath((SharedFiles() / L"made-on-windows.cryptsync").wstring());
    zip.SetCompressionFormat(CompressionFormat::SevenZip, 9);
    EXPECT_TRUE(zip.AddPath((folder.path / L"été.txt").wstring()));
}

TEST(Sync, damaged_copy_does_not_harm_the_original)
{
    TestFolder     folder;
    const fs::path plain = folder.path / L"plain" / L"a.txt";
    const fs::path crypt = folder.path / L"crypt" / L"a.txt.cryptsync";
    Write(plain, "first");
    fs::create_directories(crypt.parent_path());
    EXPECT_EQ(Sync(folder.path), ErrorNone);
    const std::string whole = Read(crypt);
    ASSERT_FALSE(whole.empty());

    // a good copy is restored
    fs::remove(plain);
    EXPECT_EQ(Sync(folder.path), ErrorNone);
    EXPECT_EQ(Read(plain), "first");

    std::string flipped = whole;
    flipped[40] ^= 0x55;
    for (const auto& damaged : {whole.substr(0, whole.size() / 2), flipped, std::string()})
    {
        Write(crypt, damaged);
        fs::last_write_time(crypt, fs::last_write_time(plain) + std::chrono::minutes(1));
        EXPECT_NE(Sync(folder.path), ErrorNone);
        EXPECT_EQ(Read(plain), "first");
    }

    // a newer good copy replaces the original
    Write(crypt, whole);
    Write(plain, "older");
    fs::last_write_time(plain, fs::last_write_time(crypt) - std::chrono::minutes(1));
    EXPECT_EQ(Sync(folder.path), ErrorNone);
    EXPECT_EQ(Read(plain), "first");
    EXPECT_EQ(fs::last_write_time(plain), fs::last_write_time(crypt));
}
