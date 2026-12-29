#include "platform.hpp"

#include <shellapi.h>
#include <shlobj.h>
#include <algorithm>
#include <cstring>
#include <limits>
#include <sstream>

namespace pastemate::platform {
namespace {
struct Format { UINT id; const char* name; };
std::vector<Format> formats() {
    return {{CF_UNICODETEXT, "CF_UNICODETEXT"},
            {RegisterClipboardFormatW(L"HTML Format"), "HTML Format"},
            {RegisterClipboardFormatW(L"Rich Text Format"), "Rich Text Format"},
            {RegisterClipboardFormatW(L"PNG"), "PNG"},
            {CF_DIBV5, "CF_DIBV5"}, {CF_DIB, "CF_DIB"}, {CF_HDROP, "CF_HDROP"}};
}
const Representation* find(const Entry& entry, const char* name) {
    auto it = std::find_if(entry.formats.begin(), entry.formats.end(), [&](const Representation& format) { return format.name == name; });
    return it == entry.formats.end() ? nullptr : &*it;
}
std::wstring utf16(const Bytes& bytes) {
    if (bytes.size() % sizeof(wchar_t) != 0) return {};
    std::wstring result(bytes.size() / sizeof(wchar_t), L'\0');
    if (!result.empty()) std::memcpy(&result[0], bytes.data(), bytes.size());
    const auto end = result.find(L'\0');
    if (end != std::wstring::npos) result.resize(end);
    return result;
}
std::wstring filename(const std::wstring& path) {
    const auto slash = path.find_last_of(L"\\/");
    return slash == std::wstring::npos ? path : path.substr(slash + 1);
}
std::wstring errorText(const wchar_t* prefix, DWORD code = GetLastError()) {
    wchar_t* buffer = nullptr;
    const DWORD length = FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
                                         nullptr, code, 0, reinterpret_cast<wchar_t*>(&buffer), 0, nullptr);
    std::wstring result(prefix);
    if (length && buffer) { result += L"："; result.append(buffer, length); LocalFree(buffer); }
    return result;
}
bool excludedByMarker() {
    const UINT excluded = RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitor");
    if (excluded && IsClipboardFormatAvailable(excluded)) return true;
    const UINT history = RegisterClipboardFormatW(L"CanIncludeInClipboardHistory");
    if (history && IsClipboardFormatAvailable(history)) {
        HGLOBAL handle = static_cast<HGLOBAL>(GetClipboardData(history));
        if (handle && GlobalSize(handle) >= sizeof(DWORD)) {
            void* data = GlobalLock(handle);
            if (data) { DWORD value; std::memcpy(&value, data, sizeof(value)); GlobalUnlock(handle); if (value == 0) return true; }
        }
    }
    return false;
}
bool ensureDataDirectory(std::wstring& directory, std::wstring& error) {
    directory = dataDirectory();
    if (directory.empty()) { error = L"无法找到本地应用数据目录"; return false; }
    if (CreateDirectoryW(directory.c_str(), nullptr) || GetLastError() == ERROR_ALREADY_EXISTS) return true;
    error = errorText(L"无法创建历史目录"); return false;
}
bool readAll(HANDLE file, Bytes& output, std::size_t size) {
    output.resize(size);
    std::size_t offset = 0;
    while (offset < size) {
        DWORD read = 0;
        DWORD chunk = static_cast<DWORD>(std::min<std::size_t>(size - offset, 1u << 20));
        if (!ReadFile(file, output.data() + offset, chunk, &read, nullptr) || read == 0) return false;
        offset += read;
    }
    return true;
}
bool writeAll(HANDLE file, const Bytes& bytes) {
    std::size_t offset = 0;
    while (offset < bytes.size()) {
        DWORD written = 0;
        DWORD chunk = static_cast<DWORD>(std::min<std::size_t>(bytes.size() - offset, 1u << 20));
        if (!WriteFile(file, bytes.data() + offset, chunk, &written, nullptr) || written == 0) return false;
        offset += written;
    }
    return true;
}
}

std::uint64_t now() {
    FILETIME value; GetSystemTimeAsFileTime(&value);
    return (static_cast<std::uint64_t>(value.dwHighDateTime) << 32) | value.dwLowDateTime;
}
std::uint64_t newId(const History& history) {
    std::uint64_t result = now();
    while (result == 0 || std::any_of(history.entries().begin(), history.entries().end(), [&](const Entry& e) { return e.id == result; })) ++result;
    return result;
}

std::vector<std::wstring> filePaths(const Entry& entry) {
    std::vector<std::wstring> result;
    const auto* data = find(entry, "CF_HDROP");
    if (!data || data->data.size() < sizeof(DROPFILES)) return result;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, data->data.size());
    if (!memory) return result;
    void* raw = GlobalLock(memory);
    if (!raw) { GlobalFree(memory); return result; }
    std::memcpy(raw, data->data.data(), data->data.size());
    GlobalUnlock(memory);
    HDROP drop = static_cast<HDROP>(memory);
    const UINT count = std::min<UINT>(DragQueryFileW(drop, 0xffffffff, nullptr, 0), 1024);
    for (UINT i = 0; i < count; ++i) {
        UINT size = DragQueryFileW(drop, i, nullptr, 0);
        if (size == 0 || size > 32767) continue;
        std::wstring value(size + 1, L'\0');
        UINT copied = DragQueryFileW(drop, i, &value[0], size + 1);
        if (copied != size) continue;
        value.resize(size); result.push_back(std::move(value));
    }
    GlobalFree(memory);
    return result;
}

bool describe(Entry& entry) {
    const auto known = formats();
    for (const auto& representation : entry.formats) {
        if (std::none_of(known.begin(), known.end(), [&](const Format& format) { return representation.name == format.name; })) return false;
    }
    const auto paths = filePaths(entry);
    const auto* text = find(entry, "CF_UNICODETEXT");
    const std::wstring value = text ? utf16(text->data) : L"";
    const bool image = find(entry, "PNG") || find(entry, "CF_DIBV5") || find(entry, "CF_DIB");
    entry.search.clear();
    if (!paths.empty()) {
        entry.kind = Kind::Files; entry.title.clear();
        for (const auto& path : paths) {
            auto name = filename(path);
            if (!entry.title.empty()) entry.title += L"、";
            entry.title += name;
            if (!entry.search.empty()) entry.search += L"\n";
            entry.search += name;
        }
    } else if (!value.empty()) {
        entry.kind = Kind::Text;
        entry.title = value.find_first_not_of(L" \t\r\n") == std::wstring::npos ? L"（空白文本）" : value;
    } else if (image) { entry.kind = Kind::Image; entry.title = L"图片"; }
    else if (text) { entry.kind = Kind::Text; entry.title = L"（空白文本）"; }
    else { entry.kind = Kind::RichText; entry.title = L"富文本"; }
    if (!value.empty()) { if (!entry.search.empty()) entry.search += L"\n"; entry.search += value; }
    return true;
}

CaptureResult capture(HWND owner, std::uint64_t id) {
    CaptureResult result;
    const DWORD sequence = GetClipboardSequenceNumber();
    if (!OpenClipboard(owner)) { result.status = CaptureStatus::Busy; return result; }
    if (excludedByMarker()) {
        CloseClipboard(); result.status = CaptureStatus::Ignored; result.sequence = sequence;
        result.message = L"已忽略标记为敏感的剪贴板内容"; return result;
    }
    Entry entry; entry.id = id; entry.time = now();
    std::size_t total = 0;
    for (const auto& format : formats()) {
        if (!format.id || !IsClipboardFormatAvailable(format.id)) continue;
        HANDLE handle = GetClipboardData(format.id);
        if (!handle) continue;
        const SIZE_T size = GlobalSize(handle);
        if (!size) continue;
        if (size > History::max_entry_bytes - total) {
            CloseClipboard(); result.status = CaptureStatus::Ignored; result.sequence = sequence;
            result.message = L"剪贴板内容超过 8 MB，未保存"; return result;
        }
        void* data = GlobalLock(handle);
        if (!data) continue;
        Representation representation; representation.name = format.name;
        auto* first = static_cast<std::uint8_t*>(data);
        representation.data.assign(first, first + size);
        GlobalUnlock(handle);
        total += size;
        entry.formats.push_back(std::move(representation));
    }
    CloseClipboard();
    if (GetClipboardSequenceNumber() != sequence) { result.status = CaptureStatus::Busy; return result; }
    result.sequence = sequence;
    if (entry.formats.empty()) { result.status = CaptureStatus::Ignored; result.message = L"此剪贴板格式暂不支持"; return result; }
    if (!describe(entry)) { result.status = CaptureStatus::Ignored; result.message = L"无法读取剪贴板内容"; return result; }
    result.status = CaptureStatus::Captured; result.entry = std::move(entry); return result;
}

bool restore(HWND owner, const Entry& entry, DWORD& writtenSequence, std::wstring& error) {
    const auto known = formats();
    struct Pending { UINT id; HGLOBAL handle; };
    std::vector<Pending> pending;
    for (const auto& format : known) {
        const auto* rep = find(entry, format.name);
        if (!rep || !format.id || rep->data.empty()) continue;
        HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, rep->data.size());
        if (!memory) { error = L"内存不足，无法恢复剪贴板"; for (auto& item : pending) GlobalFree(item.handle); return false; }
        void* data = GlobalLock(memory);
        if (!data) { GlobalFree(memory); for (auto& item : pending) GlobalFree(item.handle); error = L"无法准备剪贴板数据"; return false; }
        std::memcpy(data, rep->data.data(), rep->data.size()); GlobalUnlock(memory);
        pending.push_back({format.id, memory});
    }
    if (pending.empty()) { error = L"此记录没有可恢复的内容"; return false; }
    if (!OpenClipboard(owner)) { for (auto& item : pending) GlobalFree(item.handle); error = L"剪贴板正被其他应用使用，请重试"; return false; }
    if (!EmptyClipboard()) {
        CloseClipboard(); for (auto& item : pending) GlobalFree(item.handle); error = errorText(L"无法清空剪贴板"); return false;
    }
    bool success = true;
    for (auto& item : pending) {
        if (SetClipboardData(item.id, item.handle)) item.handle = nullptr;
        else success = false;
    }
    CloseClipboard();
    for (auto& item : pending) if (item.handle) GlobalFree(item.handle);
    writtenSequence = GetClipboardSequenceNumber();
    if (!success) error = L"部分剪贴板格式恢复失败，请重试";
    return success;
}

std::wstring dataDirectory() {
    PWSTR folder = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &folder)) || !folder) return {};
    std::wstring result(folder); CoTaskMemFree(folder); return result + L"\\PasteMate";
}
bool loadHistory(History& history, std::wstring& error) {
    std::wstring directory;
    if (!ensureDataDirectory(directory, error)) return false;
    const auto path = directory + L"\\history.bin";
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        if (GetLastError() == ERROR_FILE_NOT_FOUND) return true;
        error = errorText(L"历史记录读取失败，已暂停保存以保护原文件"); return false;
    }
    LARGE_INTEGER size{};
    constexpr std::size_t maxFile = History::max_total_bytes + History::max_entries * 16 * 144 + 4096;
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 || static_cast<std::uint64_t>(size.QuadPart) > maxFile) {
        CloseHandle(file); error = L"历史文件损坏或过大，已暂停保存以保护原文件"; return false;
    }
    Bytes bytes;
    bool read = readAll(file, bytes, static_cast<std::size_t>(size.QuadPart)); CloseHandle(file);
    std::vector<Entry> entries;
    if (!read || !decode(bytes, entries)) { error = L"历史文件损坏，已暂停保存以保护原文件"; return false; }
    for (auto& entry : entries) {
        if (!describe(entry)) { error = L"历史文件包含不支持的格式，已暂停保存以保护原文件"; return false; }
    }
    if (!history.load(std::move(entries))) { error = L"历史文件无效，已暂停保存以保护原文件"; return false; }
    return true;
}
bool saveHistory(const History& history, std::wstring& error) {
    std::wstring directory;
    if (!ensureDataDirectory(directory, error)) return false;
    const auto path = directory + L"\\history.bin";
    const auto temp = directory + L"\\history.bin.tmp";
    const Bytes bytes = encode(history);
    HANDLE file = CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) { error = errorText(L"历史记录保存失败"); return false; }
    bool ok = writeAll(file, bytes) && FlushFileBuffers(file);
    DWORD last = GetLastError(); CloseHandle(file);
    if (!ok) { DeleteFileW(temp.c_str()); error = errorText(L"历史记录保存失败", last); return false; }
    if (!MoveFileExW(temp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        last = GetLastError(); DeleteFileW(temp.c_str()); error = errorText(L"历史记录保存失败", last); return false;
    }
    return true;
}

Settings loadSettings() {
    Settings result;
    const auto path = dataDirectory() + L"\\settings.ini";
    const auto key = GetPrivateProfileIntW(L"Hotkey", L"Key", result.key, path.c_str());
    const auto modifiers = GetPrivateProfileIntW(L"Hotkey", L"Modifiers", result.modifiers, path.c_str());
    if (key > 0 && key <= 255 && (modifiers & (MOD_CONTROL | MOD_ALT)) && !(modifiers & ~(MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_WIN))) {
        result.key = key; result.modifiers = modifiers;
    }
    return result;
}
bool saveSettings(Settings settings) {
    std::wstring directory, error;
    if (!ensureDataDirectory(directory, error)) return false;
    const auto path = directory + L"\\settings.ini";
    return WritePrivateProfileStringW(L"Hotkey", L"Key", std::to_wstring(settings.key).c_str(), path.c_str()) &&
           WritePrivateProfileStringW(L"Hotkey", L"Modifiers", std::to_wstring(settings.modifiers).c_str(), path.c_str());
}
std::wstring executablePath() {
    std::vector<wchar_t> path(32768);
    DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    return length && length < path.size() ? std::wstring(path.data(), length) : L"";
}
bool startAtLogin() {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) return false;
    wchar_t data[32768]{}; DWORD size = sizeof(data), type = 0;
    LONG status = RegQueryValueExW(key, L"PasteMate", nullptr, &type, reinterpret_cast<BYTE*>(data), &size);
    RegCloseKey(key);
    const std::wstring expected = L"\"" + executablePath() + L"\"";
    return status == ERROR_SUCCESS && type == REG_SZ && size >= sizeof(wchar_t) &&
           size <= sizeof(data) && size % sizeof(wchar_t) == 0 &&
           data[size / sizeof(wchar_t) - 1] == L'\0' && _wcsicmp(data, expected.c_str()) == 0;
}
bool setStartAtLogin(bool enabled, std::wstring& error) {
    HKEY key = nullptr;
    LONG status = RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr);
    if (status != ERROR_SUCCESS) { error = errorText(L"无法更改登录启动设置", status); return false; }
    if (enabled) {
        const std::wstring path = executablePath();
        if (path.empty()) { RegCloseKey(key); error = L"无法确定应用路径"; return false; }
        const auto command = L"\"" + path + L"\"";
        status = RegSetValueExW(key, L"PasteMate", 0, REG_SZ, reinterpret_cast<const BYTE*>(command.c_str()), static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
    } else {
        status = RegDeleteValueW(key, L"PasteMate");
        if (status == ERROR_FILE_NOT_FOUND) status = ERROR_SUCCESS;
    }
    RegCloseKey(key);
    if (status != ERROR_SUCCESS) { error = errorText(L"无法更改登录启动设置", status); return false; }
    return true;
}
}
