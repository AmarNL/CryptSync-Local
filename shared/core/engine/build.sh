#!/bin/bash
# Builds the 7-Zip code and our small layer on top of it into one library: build.sh <output folder>
set -euo pipefail
ENGINE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mkdir -p "$1" && cd "$1" && pwd)"
ZIP="$ENGINE/../../lzma/CPP/7zip"

# Only the parts that read and write 7z archives. The rest of 7-Zip isn't needed.
PARTS="7zAes 7zAesRegister 7zCompressionMode 7zCrc 7zCrcOpt 7zDecode 7zEncode 7zExtract 7zFolderInStream 7zHandler 7zHandlerOut
  7zHeader 7zIn 7zOut 7zProperties 7zRegister 7zSpecStream 7zStream 7zUpdate Aes AesOpt Alloc Bcj2 Bcj2Coder Bcj2Enc Bcj2Register
  BcjCoder BcjRegister Bra Bra86 BraIA64 BranchMisc BranchRegister ByteSwap CRC CWrappers CoderMixer2 CopyCoder CopyRegister CpuArch
  CrcReg CreateCoder Delta DeltaFilter DummyOutStream DynLimBuf FileDir FileFind FileIO FileName FileStreams FilterCoder HandlerOut
  InBuffer InOutTempBuffer InStreamWithCRC IntToString ItemNameUtils LimitedStreams LzFind LzFindMt LzFindOpt LzFindPrepare Lzma2Dec
  Lzma2DecMt Lzma2Decoder Lzma2Enc Lzma2Encoder Lzma2Register LzmaDec LzmaDecoder LzmaEnc LzmaEncoder LzmaRegister MethodId
  MethodProps Md5 MtCoder MtDec MultiStream MyAes MyAesReg MyString MyVector MyWindows NewHandler OffsetStream OutBuffer OutStreamWithCRC
  ParseProperties ProgressUtils PropId PropVariant PropVariantConv RandGen Sha256 Sha256Opt Sha256Prepare Sha256Reg StreamBinder
  StreamObjects StreamUtils StringConvert StringToInt SwapBytes System Threads TimeUtils UTFConvert UniqBlocks VirtThread Wildcard"
if [ "$(uname)" = Darwin ]; then
  PARTS="$PARTS LzmaDecOpt"
  MAKEFILE=../../cmpl_mac_arm64.mak JOBS="$(sysctl -n hw.ncpu)" SETTINGS="" FLAGS="-arch arm64 -mmacosx-version-min=14.0"
else
  MAKEFILE=makefile.gcc JOBS="$(nproc)" SETTINGS="CC=clang CXX=clang++ CFLAGS_WARN_WALL=-w" FLAGS="-fPIC -D_FILE_OFFSET_BITS=64"
fi
OBJECTS=""
for part in $PARTS; do OBJECTS="$OBJECTS $OUT/$part.o"; done

make -s -j"$JOBS" -C "$ZIP/Bundles/Alone7z" -f "$MAKEFILE" $SETTINGS O="$OUT" $OBJECTS >"$OUT/7zip.log" 2>&1 || { tail -20 "$OUT/7zip.log"; exit 1; }
FLAGS="$FLAGS -O2 -DNDEBUG -D_REENTRANT -std=c++17"
clang++ $FLAGS -c "$ZIP/Archive/ArchiveExports.cpp" -o "$OUT/ArchiveExports.o"
clang++ $FLAGS -Wall -c "$ENGINE/SevenZip.cpp" -o "$OUT/SevenZip.o"
rm -f "$OUT/libSevenZip.a"
if [ "$(uname)" = Darwin ]; then
  libtool -static -no_warning_for_no_symbols -o "$OUT/libSevenZip.a" $OBJECTS "$OUT/ArchiveExports.o" "$OUT/SevenZip.o"
else
  ar rcs "$OUT/libSevenZip.a" $OBJECTS "$OUT/ArchiveExports.o" "$OUT/SevenZip.o"
fi
