// Based on the example client in 7-Zip (CPP/7zip/UI/Client7z/Client7z.cpp).
#include "StdAfx.h"

#include "../../lzma/CPP/Common/MyWindows.h"
#include "../../lzma/CPP/Common/MyInitGuid.h"
#include "../../lzma/CPP/Common/MyCom.h"
#include "../../lzma/CPP/Common/MyString.h"
#include "../../lzma/CPP/Windows/PropVariant.h"
#include "../../lzma/CPP/Windows/PropVariantConv.h"
#include "../../lzma/CPP/Windows/TimeUtils.h"
#include "../../lzma/CPP/7zip/Common/FileStreams.h"
#include "../../lzma/CPP/7zip/Archive/IArchive.h"
#include "../../lzma/CPP/7zip/ICoder.h"
#include "../../lzma/CPP/7zip/IPassword.h"

#include <atomic>
#include <sys/stat.h>

#include "../../lzma/C/Md5.h"
#include "SevenZip.h"

using namespace NWindows;

STDAPI CreateArchiver(const GUID *clsid, const GUID *iid, void **outObject);
Z7_DEFINE_GUID(CLSID_CArchiveHandler, 0x23170F69, 0x40C1, 0x278A, 0x10, 0x00, 0x00, 0x01, 0x10, 0x00, 0x00, 0x00);
Z7_DEFINE_GUID(CLSID_7z, 0x23170F69, 0x40C1, 0x278A, 0x10, 0x00, 0x00, 0x01, 0x10, 0x07, 0x00, 0x00);

static std::atomic<bool> g_stopped{false};
void SevenZipSetStopped(bool stopped) { g_stopped = stopped; }
static HRESULT KeepGoing() { return g_stopped ? E_ABORT : S_OK; }

void SevenZipMD5(const uint8_t *data, size_t size, uint8_t result[16])
{
    CMd5 md5;
    Md5_Init(&md5);
    Md5_Update(&md5, data, size);
    Md5_Final(&md5, result);
}

/// Keeps every UTF-16 unit as it is, so passwords and names give the same bytes as on Windows.
static UString Text(const uint16_t *s)
{
    UString result;
    for (; *s; s++)
        result += (wchar_t)*s;
    return result;
}

// ---- Encrypting ----

class CWriter Z7_final : public IArchiveUpdateCallback, public ICryptoGetTextPassword2, public CMyUnknownImp
{
    Z7_IFACES_IMP_UNK_2(IArchiveUpdateCallback, ICryptoGetTextPassword2)
    Z7_IFACE_COM7_IMP(IProgress)
public:
    UString Name, Password;
    UInt64 Size;
    CFiTime Modified;
    CMyComPtr<ISequentialInStream> File;
};

Z7_COM7F_IMF(CWriter::SetTotal(UInt64)) { return KeepGoing(); }
Z7_COM7F_IMF(CWriter::SetCompleted(const UInt64 *)) { return KeepGoing(); }
Z7_COM7F_IMF(CWriter::SetOperationResult(Int32)) { return S_OK; }

Z7_COM7F_IMF(CWriter::GetUpdateItemInfo(UInt32, Int32 *newData, Int32 *newProperties, UInt32 *indexInArchive))
{
    if (newData) *newData = 1;
    if (newProperties) *newProperties = 1;
    if (indexInArchive) *indexInArchive = (UInt32)(Int32)-1;
    return S_OK;
}

Z7_COM7F_IMF(CWriter::GetProperty(UInt32, PROPID id, PROPVARIANT *value))
{
    NCOM::CPropVariant prop;
    switch (id)
    {
        case kpidPath: prop = Name; break;
        case kpidSize: prop = Size; break;
        case kpidMTime: PropVariant_SetFrom_FiTime(prop, Modified); break;
        case kpidAttrib: prop = (UInt32)FILE_ATTRIBUTE_ARCHIVE; break;
        case kpidIsDir:
        case kpidIsAnti: prop = false; break;
    }
    prop.Detach(value);
    return S_OK;
}

Z7_COM7F_IMF(CWriter::GetStream(UInt32, ISequentialInStream **stream))
{
    *stream = File.Detach();
    return S_OK;
}

Z7_COM7F_IMF(CWriter::CryptoGetTextPassword2(Int32 *isDefined, BSTR *password))
{
    *isDefined = 1;
    return StringToBstr(Password, password);
}

SevenZipResult SevenZipEncrypt(const char *file, const char *archive, const uint16_t *name, const uint16_t *password, bool compress)
{
    CInFileStream *in = new CInFileStream;
    CMyComPtr<ISequentialInStream> inRef(in);
    struct stat info;
    if (!in->Open(file) || stat(file, &info) != 0)
        return kSevenZipCannotRead;

    COutFileStream *out = new COutFileStream;
    CMyComPtr<IOutStream> outRef(out);
    if (!out->Create_ALWAYS(archive))
        return kSevenZipCannotWrite;

    CMyComPtr<IOutArchive> writer;
    CMyComPtr<ISetProperties> settings;
    if (CreateArchiver(&CLSID_7z, &IID_IOutArchive, (void **)&writer) != S_OK)
        return kSevenZipCannotWrite;
    writer->QueryInterface(IID_ISetProperties, (void **)&settings);
    const wchar_t *names[] = {L"x", L"he"};   // compression level, encrypt the file list too
    NCOM::CPropVariant values[] = {(UInt32)(compress ? 5 : 0), true};
    if (!settings || settings->SetProperties(names, values, 2) != S_OK)
        return kSevenZipCannotWrite;

    CWriter *item = new CWriter;
    CMyComPtr<IArchiveUpdateCallback> itemRef(item);
    item->Name = Text(name);
    item->Password = Text(password);
    item->Size = (UInt64)info.st_size;
#ifdef __APPLE__
    item->Modified = info.st_mtimespec;
#else
    item->Modified = info.st_mtim;
#endif
    item->File = inRef;

    const HRESULT result = writer->UpdateItems(outRef, 1, item);
    if (result == E_ABORT)
        return kSevenZipStopped;
    return result == S_OK && out->Close() == S_OK ? kSevenZipOK : kSevenZipCannotWrite;
}

// ---- Decrypting ----

class COpener Z7_final : public IArchiveOpenCallback, public ICryptoGetTextPassword, public CMyUnknownImp
{
    Z7_IFACES_IMP_UNK_2(IArchiveOpenCallback, ICryptoGetTextPassword)
public:
    UString Password;
};

Z7_COM7F_IMF(COpener::SetTotal(const UInt64 *, const UInt64 *)) { return KeepGoing(); }
Z7_COM7F_IMF(COpener::SetCompleted(const UInt64 *, const UInt64 *)) { return KeepGoing(); }
Z7_COM7F_IMF(COpener::CryptoGetTextPassword(BSTR *password)) { return StringToBstr(Password, password); }

class CReader Z7_final : public IArchiveExtractCallback, public ICryptoGetTextPassword, public CMyUnknownImp
{
    Z7_IFACES_IMP_UNK_2(IArchiveExtractCallback, ICryptoGetTextPassword)
    Z7_IFACE_COM7_IMP(IProgress)
public:
    UString Password;
    UInt32 Index = 0;
    CMyComPtr<ISequentialOutStream> File;
    Int32 Result = -1;
};

Z7_COM7F_IMF(CReader::SetTotal(UInt64)) { return KeepGoing(); }
Z7_COM7F_IMF(CReader::SetCompleted(const UInt64 *)) { return KeepGoing(); }
Z7_COM7F_IMF(CReader::PrepareOperation(Int32)) { return S_OK; }
Z7_COM7F_IMF(CReader::CryptoGetTextPassword(BSTR *password)) { return StringToBstr(Password, password); }

Z7_COM7F_IMF(CReader::GetStream(UInt32 index, ISequentialOutStream **stream, Int32 mode))
{
    *stream = NULL;
    if (index == Index && mode == NArchive::NExtract::NAskMode::kExtract)
        *stream = File.Detach();
    return S_OK;
}

Z7_COM7F_IMF(CReader::SetOperationResult(Int32 result))
{
    Result = result;
    return S_OK;
}

SevenZipResult SevenZipDecrypt(const char *archive, const char *file, const uint16_t *password)
{
    CInFileStream *in = new CInFileStream;
    CMyComPtr<IInStream> inRef(in);
    if (!in->Open(archive))
        return kSevenZipCannotRead;

    CMyComPtr<IInArchive> reader;
    if (CreateArchiver(&CLSID_7z, &IID_IInArchive, (void **)&reader) != S_OK)
        return kSevenZipCannotOpen;
    COpener *opener = new COpener;
    CMyComPtr<IArchiveOpenCallback> openerRef(opener);
    opener->Password = Text(password);
    const UInt64 searchLimit = 0;   // the archive must begin at the start of the file
    const HRESULT opened = reader->Open(inRef, &searchLimit, opener);
    if (opened != S_OK)
        return opened == E_ABORT ? kSevenZipStopped : kSevenZipCannotOpen;

    UInt32 count = 0;
    reader->GetNumberOfItems(&count);
    NCOM::CPropVariant isFolder;
    if (count != 1 || reader->GetProperty(0, kpidIsDir, &isFolder) != S_OK || (isFolder.vt == VT_BOOL && isFolder.boolVal != VARIANT_FALSE))
        return kSevenZipNotOneFile;

    COutFileStream *out = new COutFileStream;
    CMyComPtr<ISequentialOutStream> outRef(out);
    if (!out->Create_ALWAYS(file))
        return kSevenZipCannotWrite;

    CReader *item = new CReader;
    CMyComPtr<IArchiveExtractCallback> itemRef(item);
    item->Password = Text(password);
    item->File = outRef;
    const HRESULT result = reader->Extract(NULL, (UInt32)(Int32)-1, 0, item);
    if (result == E_ABORT)
        return kSevenZipStopped;
    if (result != S_OK)
        return kSevenZipCannotWrite;
    if (item->Result != NArchive::NExtract::NOperationResult::kOK)
        return kSevenZipDamaged;
    return out->Close() == S_OK ? kSevenZipOK : kSevenZipCannotWrite;
}
