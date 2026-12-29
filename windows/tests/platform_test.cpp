#include "../src/platform.hpp"

#include <shellapi.h>
#include <shlobj.h>
#include <cstdlib>
#include <cstring>
#include <iostream>

using namespace pastemate;
static int checks = 0;
static void require(bool value, const char* message) {
    if (!value) { std::cerr << "FAIL: " << message << '\n'; std::exit(1); }
    ++checks;
}
static Bytes textBytes(const std::wstring& text) {
    const auto* begin = reinterpret_cast<const std::uint8_t*>(text.c_str());
    return Bytes(begin, begin + (text.size() + 1) * sizeof(wchar_t));
}

int main(int argc, char** argv) {
    if (argc < 2 || std::strcmp(argv[1], "--isolated") != 0) {
        std::cerr << "Use only in a disposable Windows account or Wine prefix: --isolated [--clipboard]\n";
        return 2;
    }
    const bool clipboard = argc == 3 && std::strcmp(argv[2], "--clipboard") == 0;
    const auto directory = platform::dataDirectory();
    require(!directory.empty() && GetFileAttributesW(directory.c_str()) == INVALID_FILE_ATTRIBUTES,
            "test requires a fresh PasteMate data directory");
    HKEY key = nullptr;
    const wchar_t* runKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    require(RegCreateKeyExW(HKEY_CURRENT_USER, runKey, 0, nullptr, 0, KEY_QUERY_VALUE | KEY_SET_VALUE,
                            nullptr, &key, nullptr) == ERROR_SUCCESS, "open isolated login registry");
    require(RegQueryValueExW(key, L"PasteMate", nullptr, nullptr, nullptr, nullptr) == ERROR_FILE_NOT_FOUND,
            "test requires no existing PasteMate startup entry");

    Entry first; first.id = 1; first.time = 1;
    first.formats = {{"CF_UNICODETEXT", textBytes(L"中文 Alpha")}};
    require(platform::describe(first) && first.title == L"中文 Alpha", "describe Unicode text");
    Entry second; second.id = 2; second.time = 2;
    second.formats = {{"CF_UNICODETEXT", textBytes(L"Beta")}};
    require(platform::describe(second), "describe second item");
    const std::wstring path = L"C:\\test\\示例.png";
    Entry file; file.id = 9; file.time = 9;
    Bytes drop(sizeof(DROPFILES) + (path.size() + 2) * sizeof(wchar_t), 0);
    DROPFILES header{}; header.pFiles = sizeof(DROPFILES); header.fWide = TRUE;
    std::memcpy(drop.data(), &header, sizeof(header));
    std::memcpy(drop.data() + sizeof(header), path.c_str(), (path.size() + 1) * sizeof(wchar_t));
    file.formats = {{"CF_HDROP", std::move(drop)}};
    require(platform::describe(file) && file.kind == Kind::Files && file.title == L"示例.png",
            "describe Unicode file reference");
    require(platform::filePaths(file) == std::vector<std::wstring>{path}, "read file reference");
    History history;
    require(history.add(first) && history.add(second) && history.promote(1, 5), "promote restored item");
    std::wstring error;
    require(platform::saveHistory(history, error), "save history");
    History loaded;
    require(platform::loadHistory(loaded, error) && loaded.entries().size() == 2 &&
            loaded.entries()[0].id == 1 && loaded.entries()[0].title == L"中文 Alpha", "load promoted Unicode history");
    require(loaded.filtered(L"Alpha").size() == 1, "search loaded history");
    require(platform::saveSettings({'P', MOD_CONTROL | MOD_SHIFT}), "save hotkey");
    const auto settings = platform::loadSettings();
    require(settings.key == 'P' && settings.modifiers == (MOD_CONTROL | MOD_SHIFT), "load hotkey");
    require(platform::setStartAtLogin(true, error) && platform::startAtLogin(), "enable login startup");
    require(platform::setStartAtLogin(false, error) && !platform::startAtLogin(), "disable login startup");
    const wchar_t unterminated[] = {L'X'};
    require(RegSetValueExW(key, L"PasteMate", 0, REG_SZ, reinterpret_cast<const BYTE*>(unterminated),
                           sizeof(unterminated)) == ERROR_SUCCESS && !platform::startAtLogin(), "reject malformed registry value");
    RegDeleteValueW(key, L"PasteMate");
    RegCloseKey(key);

    if (clipboard) {
        HWND owner = CreateWindowExW(0, L"STATIC", L"PasteMate test", WS_OVERLAPPED,
                                     0, 0, 10, 10, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        require(owner != nullptr, "create clipboard owner");
        DWORD sequence = 0;
        require(platform::restore(owner, first, sequence, error), "restore Unicode clipboard");
        auto captured = platform::capture(owner, 3);
        require(captured.status == platform::CaptureStatus::Captured && captured.entry.title == L"中文 Alpha",
                "capture restored Unicode clipboard");
        require(platform::restore(owner, file, sequence, error), "restore file clipboard");
        captured = platform::capture(owner, 5);
        require(captured.status == platform::CaptureStatus::Captured && platform::filePaths(captured.entry) == std::vector<std::wstring>{path},
                "capture restored file clipboard");
        require(OpenClipboard(owner) != FALSE && EmptyClipboard() != FALSE, "open clipboard for marker");
        const UINT marker = RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitor");
        HGLOBAL payload = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, 1);
        require(marker && payload && SetClipboardData(marker, payload), "set sensitive marker");
        CloseClipboard();
        require(platform::capture(owner, 4).status == platform::CaptureStatus::Ignored, "ignore sensitive clipboard");
        DestroyWindow(owner);
    }
    DeleteFileW((directory + L"\\history.bin").c_str());
    DeleteFileW((directory + L"\\settings.ini").c_str());
    RemoveDirectoryW(directory.c_str());
    std::cout << "PASS: " << checks << " Windows platform checks";
    if (!clipboard) std::cout << " (clipboard integration skipped)";
    std::cout << '\n';
}
