#pragma once
#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#include <windows.h>
#include "history.hpp"

namespace pastemate::platform {
enum class CaptureStatus { Captured, Ignored, Busy };
struct CaptureResult {
    CaptureStatus status = CaptureStatus::Ignored;
    Entry entry;
    std::wstring message;
    DWORD sequence = 0;
};
struct Settings { UINT key = 'V'; UINT modifiers = MOD_CONTROL | MOD_ALT; };

std::uint64_t now();
std::uint64_t newId(const History& history);
CaptureResult capture(HWND owner, std::uint64_t id);
bool restore(HWND owner, const Entry& entry, DWORD& writtenSequence, std::wstring& error);
bool describe(Entry& entry);
std::vector<std::wstring> filePaths(const Entry& entry);
std::wstring dataDirectory();
bool loadHistory(History& history, std::wstring& error);
bool saveHistory(const History& history, std::wstring& error);
Settings loadSettings();
bool saveSettings(Settings settings);
bool startAtLogin();
bool setStartAtLogin(bool enabled, std::wstring& error);
std::wstring executablePath();
}
