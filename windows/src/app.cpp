#include "platform.hpp"
#include "preview.hpp"

#include <windowsx.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <gdiplus.h>
#include <algorithm>
#include <cmath>
#include <clocale>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace {
using namespace pastemate;
constexpr wchar_t windowClass[] = L"PasteMate.History.Window";
constexpr wchar_t instanceMutex[] = L"Local\\PasteMate.ClipboardHistory";
constexpr UINT WM_TRAY = WM_APP + 1;
constexpr UINT WM_SHOW_HISTORY = WM_APP + 2;
constexpr UINT WM_EXIT_APP = WM_APP + 3;
constexpr UINT TIMER_CLIPBOARD = 1;
constexpr UINT TIMER_NUMBER = 2;
constexpr UINT IDI_PASTEMATE = 101;
constexpr UINT IDD_HOTKEY = 201;
constexpr UINT IDC_HOTKEY = 1001;
constexpr UINT MENU_SHOW = 401;
constexpr UINT MENU_HOTKEY = 402;
constexpr UINT MENU_LOGIN = 403;
constexpr UINT MENU_EXIT = 404;
constexpr int cardWidth = 220;
constexpr int cardGap = 10;
constexpr int edge = 10;
constexpr int headerHeight = 38;
constexpr int panelHeight = 300;

struct Palette {
    COLORREF canvas, header, card, selected, border, selectedBorder, text, secondary, accent, badge;
};
Palette palette() {
    DWORD light = 1, size = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
    if (!light) return {RGB(26,33,43), RGB(33,56,79), RGB(41,51,64), RGB(41,74,107), RGB(66,87,110), RGB(48,138,225), RGB(239,244,248), RGB(170,183,197), RGB(111,181,246), RGB(48,83,119)};
    return {RGB(246,250,254), RGB(219,237,252), RGB(255,255,255), RGB(219,237,255), RGB(214,230,245), RGB(68,153,243), RGB(30,39,50), RGB(104,115,128), RGB(30,120,220), RGB(220,236,252)};
}
std::wstring kindName(Kind kind) {
    switch (kind) { case Kind::Files: return L"文件"; case Kind::Image: return L"图片"; case Kind::RichText: return L"富文本"; default: return L"文本"; }
}
std::wstring relativeTime(std::uint64_t timestamp) {
    const auto current = platform::now();
    const auto seconds = current > timestamp ? (current - timestamp) / 10000000ULL : 0;
    if (seconds < 60) return L"刚刚";
    if (seconds < 3600) return std::to_wstring(seconds / 60) + L" 分钟前";
    if (seconds < 86400) return std::to_wstring(seconds / 3600) + L" 小时前";
    return std::to_wstring(seconds / 86400) + L" 天前";
}
void roundedRect(Gdiplus::Graphics& graphics, const Gdiplus::RectF& rect, float radius, COLORREF fill, COLORREF border, float borderWidth) {
    Gdiplus::GraphicsPath path;
    const float d = radius * 2;
    path.AddArc(rect.X, rect.Y, d, d, 180, 90);
    path.AddArc(rect.GetRight() - d, rect.Y, d, d, 270, 90);
    path.AddArc(rect.GetRight() - d, rect.GetBottom() - d, d, d, 0, 90);
    path.AddArc(rect.X, rect.GetBottom() - d, d, d, 90, 90);
    path.CloseFigure();
    Gdiplus::SolidBrush brush(Gdiplus::Color(255, GetRValue(fill), GetGValue(fill), GetBValue(fill)));
    Gdiplus::Pen pen(Gdiplus::Color(255, GetRValue(border), GetGValue(border), GetBValue(border)), borderWidth);
    graphics.FillPath(&brush, &path); graphics.DrawPath(&pen, &path);
}
bool hasPreview(const Entry& entry) {
    if (entry.kind == Kind::Files || entry.kind == Kind::Image) return true;
    return std::any_of(entry.formats.begin(), entry.formats.end(), [](const Representation& format) {
        return format.name == "PNG" || format.name == "CF_DIBV5" || format.name == "CF_DIB";
    });
}
}

class Application {
public:
    explicit Application(HINSTANCE instance) : instance_(instance) {}
    int run(int showCommand);
private:
    static LRESULT CALLBACK windowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam);
    static LRESULT CALLBACK editProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam, UINT_PTR id, DWORD_PTR reference);
    static INT_PTR CALLBACK hotkeyProc(HWND dialog, UINT message, WPARAM wParam, LPARAM lParam);
    LRESULT handle(UINT message, WPARAM wParam, LPARAM lParam);
    void showHistory();
    void hideHistory();
    void paint();
    void resize();
    void refresh();
    void scroll(int delta);
    void moveSelection(int delta);
    void ensureSelectionVisible();
    void processClipboard();
    void persist();
    void restore(std::uint64_t id);
    void removeSelected();
    void handleKey(UINT key, bool down, bool fromEdit, LPARAM eventInfo);
    void selectNumber(unsigned digit);
    void finishPending();
    void cancelPending();
    void trayMenu();
    void notify(const std::wstring& message);
    void createTray();
    void configureHotkey();
    bool updateHotkey(platform::Settings settings);
    int scale(int value) const { return MulDiv(value, static_cast<int>(dpi_), 96); }
    std::vector<std::size_t> filtered_;
    const Entry* selectedEntry() const;
    std::wstring hotkeyLabel() const;

    HINSTANCE instance_;
    HWND window_ = nullptr;
    HWND search_ = nullptr;
    HICON icon_ = nullptr;
    HFONT font_ = nullptr;
    HFONT smallFont_ = nullptr;
    HBRUSH editBrush_ = nullptr;
    UINT dpi_ = 96;
    UINT taskbarCreated_ = 0;
    int hotkeyId_ = 1;
    bool hotkeyRegistered_ = false;
    bool clipboardListener_ = false;
    bool canSave_ = true;
    bool shown_ = false;
    bool numbers_ = false;
    bool composing_ = false;
    bool dragging_ = false;
    bool dragMoved_ = false;
    int dragStartX_ = 0;
    std::size_t dragStartIndex_ = 0;
    int wheel_ = 0;
    int clipboardRetries_ = 0;
    DWORD lastSequence_ = 0;
    std::uint64_t selected_ = 0;
    std::uint64_t pending_ = 0;
    std::uint64_t numberBase_ = 0;
    std::wstring digits_;
    std::wstring query_;
    std::wstring notice_;
    std::wstring storageError_;
    std::size_t first_ = 0;
    platform::Settings settings_;
    History history_;
    NOTIFYICONDATAW tray_{};
    std::unique_ptr<PreviewWorker> previews_;
    std::map<std::uint64_t, std::shared_ptr<Gdiplus::Bitmap>> previewCache_;
};

int Application::run(int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    std::setlocale(LC_CTYPE, "");
    INITCOMMONCONTROLSEX controls{sizeof(controls), ICC_WIN95_CLASSES | ICC_STANDARD_CLASSES};
    InitCommonControlsEx(&controls);
    WNDCLASSEXW cls{}; cls.cbSize = sizeof(cls); cls.hInstance = instance_; cls.lpfnWndProc = windowProc;
    cls.lpszClassName = windowClass; cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    cls.hIcon = static_cast<HICON>(LoadImageW(instance_, MAKEINTRESOURCEW(IDI_PASTEMATE), IMAGE_ICON, 32, 32, LR_DEFAULTCOLOR));
    if (!RegisterClassExW(&cls)) return 1;
    window_ = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, windowClass, L"PasteMate", WS_POPUP,
                              0, 0, 900, panelHeight, nullptr, nullptr, instance_, this);
    if (!window_) return 1;
    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) { TranslateMessage(&message); DispatchMessageW(&message); }
    return static_cast<int>(message.wParam);
}

LRESULT CALLBACK Application::windowProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    auto* self = reinterpret_cast<Application*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
        self = static_cast<Application*>(reinterpret_cast<CREATESTRUCTW*>(lParam)->lpCreateParams);
        self->window_ = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    return self ? self->handle(message, wParam, lParam) : DefWindowProcW(hwnd, message, wParam, lParam);
}

LRESULT CALLBACK Application::editProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam, UINT_PTR, DWORD_PTR reference) {
    auto* self = reinterpret_cast<Application*>(reference);
    if (message == WM_IME_STARTCOMPOSITION) self->composing_ = true;
    if (message == WM_IME_ENDCOMPOSITION) self->composing_ = false;
    if ((message == WM_KEYDOWN || message == WM_SYSKEYDOWN || message == WM_KEYUP || message == WM_SYSKEYUP) && !self->composing_) {
        const bool down = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
        const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
        const bool alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
        if (wParam == VK_CONTROL || (down && (wParam == VK_RETURN || wParam == VK_ESCAPE || (ctrl && !alt && ((wParam >= '0' && wParam <= '9') || (wParam >= VK_NUMPAD0 && wParam <= VK_NUMPAD9) || wParam == 'F'))))) {
            self->handleKey(static_cast<UINT>(wParam), down, true, lParam); return 0;
        }
    }
    return DefSubclassProc(hwnd, message, wParam, lParam);
}

LRESULT Application::handle(UINT message, WPARAM wParam, LPARAM lParam) {
    if (message == taskbarCreated_ && taskbarCreated_) { createTray(); return 0; }
    switch (message) {
    case WM_CREATE: {
        dpi_ = GetDpiForWindow(window_);
        icon_ = static_cast<HICON>(LoadImageW(instance_, MAKEINTRESOURCEW(IDI_PASTEMATE), IMAGE_ICON, 32, 32, LR_DEFAULTCOLOR));
        if (!icon_) icon_ = LoadIconW(nullptr, IDI_APPLICATION);
        taskbarCreated_ = RegisterWindowMessageW(L"TaskbarCreated");
        settings_ = platform::loadSettings();
        canSave_ = platform::loadHistory(history_, storageError_);
        filtered_ = history_.filtered(L"");
        if (!filtered_.empty()) selected_ = history_.entries()[filtered_.front()].id;
        search_ = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL,
                                  0, 0, 100, 25, window_, nullptr, instance_, nullptr);
        if (!search_) return -1;
        SetWindowSubclass(search_, editProc, 1, reinterpret_cast<DWORD_PTR>(this));
        SendMessageW(search_, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(L"搜索文本或文件名"));
        clipboardListener_ = AddClipboardFormatListener(window_) != FALSE;
        lastSequence_ = GetClipboardSequenceNumber();
        hotkeyRegistered_ = RegisterHotKey(window_, hotkeyId_, settings_.modifiers | MOD_NOREPEAT, settings_.key) != FALSE;
        previews_ = std::make_unique<PreviewWorker>(window_);
        createTray(); resize();
        if (!hotkeyRegistered_) notify(L"全局快捷键注册失败，请在菜单中重新设置。");
        if (!clipboardListener_) notify(L"无法监听剪贴板，请重新启动 PasteMate。");
        return 0;
    }
    case WM_PASTEMATE_PREVIEW: {
        std::unique_ptr<PreviewResult> result(reinterpret_cast<PreviewResult*>(lParam));
        if (result) {
            if (previewCache_.size() >= 30) previewCache_.erase(previewCache_.begin());
            previewCache_[result->id] = std::move(result->bitmap);
            if (shown_) InvalidateRect(window_, nullptr, FALSE);
        }
        return 0;
    }
    case WM_TRAY:
        if (lParam == WM_LBUTTONUP || lParam == WM_LBUTTONDBLCLK) showHistory();
        else if (lParam == WM_RBUTTONUP || lParam == WM_CONTEXTMENU) trayMenu();
        return 0;
    case WM_SHOW_HISTORY: showHistory(); return 0;
    case WM_EXIT_APP: DestroyWindow(window_); return 0;
    case WM_HOTKEY: if (static_cast<int>(wParam) == hotkeyId_) showHistory(); return 0;
    case WM_CLIPBOARDUPDATE:
        if (GetClipboardSequenceNumber() != lastSequence_) { clipboardRetries_ = 0; SetTimer(window_, TIMER_CLIPBOARD, 120, nullptr); }
        return 0;
    case WM_TIMER:
        if (wParam == TIMER_CLIPBOARD) { KillTimer(window_, TIMER_CLIPBOARD); processClipboard(); }
        else if (wParam == TIMER_NUMBER) { KillTimer(window_, TIMER_NUMBER); finishPending(); }
        return 0;
    case WM_COMMAND:
        if (reinterpret_cast<HWND>(lParam) == search_ && HIWORD(wParam) == EN_CHANGE) {
            const int length = GetWindowTextLengthW(search_);
            std::wstring text(static_cast<std::size_t>(length) + 1, L'\0');
            GetWindowTextW(search_, &text[0], length + 1); text.resize(static_cast<std::size_t>(length));
            query_ = std::move(text); first_ = 0; cancelPending(); refresh();
        }
        return 0;
    case WM_ACTIVATE:
        if (LOWORD(wParam) == WA_INACTIVE && shown_) hideHistory();
        return 0;
    case WM_KEYDOWN: case WM_SYSKEYDOWN: handleKey(static_cast<UINT>(wParam), true, false, lParam); return 0;
    case WM_KEYUP: case WM_SYSKEYUP: handleKey(static_cast<UINT>(wParam), false, false, lParam); return 0;
    case WM_MOUSEWHEEL: case WM_MOUSEHWHEEL: {
        const int delta = GET_WHEEL_DELTA_WPARAM(wParam);
        wheel_ += message == WM_MOUSEHWHEEL ? delta : -delta;
        while (wheel_ >= WHEEL_DELTA) { scroll(1); wheel_ -= WHEEL_DELTA; }
        while (wheel_ <= -WHEEL_DELTA) { scroll(-1); wheel_ += WHEEL_DELTA; }
        return 0;
    }
    case WM_LBUTTONDOWN: {
        const int x = GET_X_LPARAM(lParam), y = GET_Y_LPARAM(lParam);
        if (y >= scale(headerHeight)) { dragging_ = true; dragMoved_ = false; dragStartX_ = x; dragStartIndex_ = first_; SetCapture(window_); }
        return 0;
    }
    case WM_MOUSEMOVE:
        if (dragging_) {
            const int difference = GET_X_LPARAM(lParam) - dragStartX_;
            if (std::abs(difference) > scale(8)) dragMoved_ = true;
            if (dragMoved_ && !filtered_.empty()) {
                const int steps = static_cast<int>(std::round(-static_cast<double>(difference) / scale(cardWidth + cardGap)));
                const int next = std::clamp(static_cast<int>(dragStartIndex_) + steps, 0, static_cast<int>(filtered_.size()) - 1);
                if (first_ != static_cast<std::size_t>(next)) { first_ = static_cast<std::size_t>(next); cancelPending(); InvalidateRect(window_, nullptr, FALSE); }
            }
        }
        return 0;
    case WM_LBUTTONUP:
        if (dragging_) {
            dragging_ = false; ReleaseCapture();
            if (!dragMoved_) {
                const int x = GET_X_LPARAM(lParam) - scale(edge), y = GET_Y_LPARAM(lParam);
                const int step = scale(cardWidth + cardGap), width = scale(cardWidth);
                RECT bounds{}; GetClientRect(window_, &bounds);
                const int top = scale(headerHeight + 12) + ((!storageError_.empty() || !notice_.empty()) ? scale(24) : 0);
                if (x >= 0 && y >= top && y < bounds.bottom - scale(12)) {
                    const auto offset = static_cast<std::size_t>(x / step);
                    if (x % step < width && first_ + offset < filtered_.size()) restore(history_.entries()[filtered_[first_ + offset]].id);
                }
            }
        }
        return 0;
    case WM_CAPTURECHANGED: dragging_ = false; return 0;
    case WM_SIZE: resize(); return 0;
    case WM_DPICHANGED: {
        dpi_ = HIWORD(wParam);
        if (shown_) {
            const auto* proposed = reinterpret_cast<RECT*>(lParam);
            MONITORINFO info{}; info.cbSize = sizeof(info);
            if (proposed && GetMonitorInfoW(MonitorFromRect(proposed, MONITOR_DEFAULTTONEAREST), &info)) {
                SetWindowPos(window_, HWND_TOPMOST, info.rcWork.left, info.rcWork.bottom - scale(panelHeight),
                             info.rcWork.right - info.rcWork.left, scale(panelHeight), SWP_NOACTIVATE);
            }
        }
        resize();
        return 0;
    }
    case WM_SETTINGCHANGE:
        resize(); InvalidateRect(window_, nullptr, TRUE); return 0;
    case WM_CTLCOLOREDIT: {
        const auto p = palette(); HDC dc = reinterpret_cast<HDC>(wParam);
        SetTextColor(dc, p.text); SetBkColor(dc, p.card); return reinterpret_cast<LRESULT>(editBrush_);
    }
    case WM_ERASEBKGND: return 1;
    case WM_PAINT: paint(); return 0;
    case WM_CLOSE: hideHistory(); return 0;
    case WM_QUERYENDSESSION: return TRUE;
    case WM_ENDSESSION: if (wParam) DestroyWindow(window_); return 0;
    case WM_DESTROY: {
        KillTimer(window_, TIMER_CLIPBOARD); KillTimer(window_, TIMER_NUMBER);
        if (clipboardListener_) RemoveClipboardFormatListener(window_);
        if (hotkeyRegistered_) UnregisterHotKey(window_, hotkeyId_);
        Shell_NotifyIconW(NIM_DELETE, &tray_);
        previews_.reset();
        MSG pending{};
        while (PeekMessageW(&pending, window_, WM_PASTEMATE_PREVIEW, WM_PASTEMATE_PREVIEW, PM_REMOVE)) delete reinterpret_cast<PreviewResult*>(pending.lParam);
        if (font_) DeleteObject(font_);
        if (smallFont_) DeleteObject(smallFont_);
        if (editBrush_) DeleteObject(editBrush_);
        if (icon_ && icon_ != LoadIconW(nullptr, IDI_APPLICATION)) DestroyIcon(icon_);
        PostQuitMessage(0); return 0;
    }
    default: return DefWindowProcW(window_, message, wParam, lParam);
    }
}

void Application::createTray() {
    tray_ = {}; tray_.cbSize = sizeof(tray_); tray_.hWnd = window_; tray_.uID = 1;
    tray_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP; tray_.uCallbackMessage = WM_TRAY; tray_.hIcon = icon_;
    lstrcpynW(tray_.szTip, L"PasteMate — 剪贴板历史", ARRAYSIZE(tray_.szTip));
    Shell_NotifyIconW(NIM_ADD, &tray_);
}
void Application::notify(const std::wstring& message) {
    NOTIFYICONDATAW info{}; info.cbSize = sizeof(info); info.hWnd = window_; info.uID = 1; info.uFlags = NIF_INFO;
    lstrcpynW(info.szInfoTitle, L"PasteMate", ARRAYSIZE(info.szInfoTitle));
    lstrcpynW(info.szInfo, message.c_str(), ARRAYSIZE(info.szInfo)); info.dwInfoFlags = NIIF_WARNING;
    Shell_NotifyIconW(NIM_MODIFY, &info);
}
std::wstring Application::hotkeyLabel() const {
    std::wstring label;
    if (settings_.modifiers & MOD_CONTROL) label += L"Ctrl+";
    if (settings_.modifiers & MOD_ALT) label += L"Alt+";
    if (settings_.modifiers & MOD_SHIFT) label += L"Shift+";
    if (settings_.modifiers & MOD_WIN) label += L"Win+";
    UINT scan = MapVirtualKeyW(settings_.key, MAPVK_VK_TO_VSC);
    wchar_t name[96]{};
    if (GetKeyNameTextW(static_cast<LONG>(scan << 16), name, ARRAYSIZE(name))) label += name;
    else label += std::to_wstring(settings_.key);
    return label;
}
void Application::trayMenu() {
    HMENU menu = CreatePopupMenu();
    const auto show = L"显示剪贴板历史  " + hotkeyLabel();
    AppendMenuW(menu, MF_STRING, MENU_SHOW, show.c_str());
    AppendMenuW(menu, MF_STRING, MENU_HOTKEY, L"快捷键设置…");
    AppendMenuW(menu, MF_STRING | (platform::startAtLogin() ? MF_CHECKED : MF_UNCHECKED), MENU_LOGIN, L"登录时启动");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, MENU_EXIT, L"退出 PasteMate");
    POINT point{}; GetCursorPos(&point); SetForegroundWindow(window_);
    const UINT choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y, 0, window_, nullptr);
    DestroyMenu(menu); PostMessageW(window_, WM_NULL, 0, 0);
    if (choice == MENU_SHOW) showHistory();
    else if (choice == MENU_HOTKEY) configureHotkey();
    else if (choice == MENU_LOGIN) {
        std::wstring error;
        if (!platform::setStartAtLogin(!platform::startAtLogin(), error)) MessageBoxW(window_, error.c_str(), L"登录启动设置", MB_OK | MB_ICONWARNING);
    } else if (choice == MENU_EXIT) DestroyWindow(window_);
}

void Application::showHistory() {
    cancelPending(); numbers_ = false; query_.clear();
    SetWindowTextW(search_, L"");
    first_ = 0; refresh();
    selected_ = filtered_.empty() ? 0 : history_.entries()[filtered_.front()].id;
    POINT point{}; GetCursorPos(&point);
    HMONITOR monitor = MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{}; info.cbSize = sizeof(info); GetMonitorInfoW(monitor, &info);
    shown_ = true;
    SetWindowPos(window_, HWND_TOPMOST, info.rcWork.left, info.rcWork.bottom - scale(panelHeight), info.rcWork.right - info.rcWork.left, scale(panelHeight), SWP_SHOWWINDOW);
    SetForegroundWindow(window_); SetFocus(window_); InvalidateRect(window_, nullptr, TRUE);
}
void Application::hideHistory() {
    shown_ = false; numbers_ = false; cancelPending(); ShowWindow(window_, SW_HIDE);
}
void Application::resize() {
    if (!window_ || !search_) return;
    if (font_) DeleteObject(font_);
    if (smallFont_) DeleteObject(smallFont_);
    if (editBrush_) DeleteObject(editBrush_);
    font_ = CreateFontW(-scale(14), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    smallFont_ = CreateFontW(-scale(12), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    editBrush_ = CreateSolidBrush(palette().card);
    SendMessageW(search_, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
    RECT rect{}; GetClientRect(window_, &rect);
    const int width = std::min(scale(340), std::max(scale(180), static_cast<int>(rect.right) - scale(160)));
    SetWindowPos(search_, nullptr, (rect.right - width) / 2, scale(6), width, scale(26), SWP_NOZORDER | SWP_NOACTIVATE);
}
void Application::refresh() {
    filtered_ = history_.filtered(query_);
    if (filtered_.empty()) { selected_ = 0; first_ = 0; }
    else {
        if (first_ >= filtered_.size()) first_ = filtered_.size() - 1;
        if (!selectedEntry()) selected_ = history_.entries()[filtered_.front()].id;
    }
    if (shown_) InvalidateRect(window_, nullptr, FALSE);
}
const Entry* Application::selectedEntry() const {
    for (auto index : filtered_) if (history_.entries()[index].id == selected_) return &history_.entries()[index];
    return nullptr;
}
void Application::scroll(int delta) {
    if (filtered_.empty()) return;
    const int next = std::clamp(static_cast<int>(first_) + delta, 0, static_cast<int>(filtered_.size()) - 1);
    if (first_ != static_cast<std::size_t>(next)) { first_ = static_cast<std::size_t>(next); cancelPending(); InvalidateRect(window_, nullptr, FALSE); }
}
void Application::moveSelection(int delta) {
    if (filtered_.empty()) return;
    int current = -1;
    for (std::size_t i = 0; i < filtered_.size(); ++i) if (history_.entries()[filtered_[i]].id == selected_) { current = static_cast<int>(i); break; }
    if (current < 0) current = delta > 0 ? -1 : static_cast<int>(filtered_.size());
    const int next = std::clamp(current + delta, 0, static_cast<int>(filtered_.size()) - 1);
    selected_ = history_.entries()[filtered_[static_cast<std::size_t>(next)]].id;
    ensureSelectionVisible(); InvalidateRect(window_, nullptr, FALSE);
}
void Application::ensureSelectionVisible() {
    std::size_t index = 0;
    while (index < filtered_.size() && history_.entries()[filtered_[index]].id != selected_) ++index;
    if (index == filtered_.size()) return;
    RECT rect{}; GetClientRect(window_, &rect);
    const int slots = std::max(1, (static_cast<int>(rect.right) - scale(edge) + scale(cardGap)) / scale(cardWidth + cardGap));
    if (index < first_) first_ = index;
    else if (index >= first_ + static_cast<std::size_t>(slots)) first_ = index - static_cast<std::size_t>(slots) + 1;
}
void Application::processClipboard() {
    if (GetClipboardSequenceNumber() == lastSequence_) return;
    auto captured = platform::capture(window_, platform::newId(history_));
    if (captured.status == platform::CaptureStatus::Busy) {
        if (++clipboardRetries_ < 12) SetTimer(window_, TIMER_CLIPBOARD, 150, nullptr);
        else { notice_ = L"剪贴板正被其他应用使用，未能读取"; if (shown_) InvalidateRect(window_, nullptr, FALSE); }
        return;
    }
    lastSequence_ = captured.sequence;
    if (captured.status == platform::CaptureStatus::Ignored) { notice_ = captured.message; if (shown_) InvalidateRect(window_, nullptr, FALSE); return; }
    if (history_.add(std::move(captured.entry))) { notice_.clear(); refresh(); persist(); }
}
void Application::persist() {
    if (!canSave_) return;
    std::wstring error;
    if (!platform::saveHistory(history_, error)) { storageError_ = error; if (shown_) InvalidateRect(window_, nullptr, FALSE); }
    else storageError_.clear();
}
void Application::restore(std::uint64_t id) {
    auto it = std::find_if(history_.entries().begin(), history_.entries().end(), [&](const Entry& entry) { return entry.id == id; });
    if (it == history_.entries().end()) return;
    std::wstring error; DWORD sequence = lastSequence_;
    if (!platform::restore(window_, *it, sequence, error)) { lastSequence_ = sequence; notice_ = error; InvalidateRect(window_, nullptr, FALSE); return; }
    lastSequence_ = sequence;
    history_.promote(id, platform::now()); selected_ = id; first_ = 0; notice_.clear(); refresh(); persist(); hideHistory();
}
void Application::removeSelected() {
    if (!selected_) return;
    const auto id = selected_;
    if (history_.erase(id)) { previewCache_.erase(id); selected_ = 0; refresh(); persist(); }
}
void Application::cancelPending() { KillTimer(window_, TIMER_NUMBER); pending_ = 0; numberBase_ = 0; digits_.clear(); }
void Application::finishPending() {
    const auto id = pending_; cancelPending();
    if (id && shown_) restore(id);
}
void Application::selectNumber(unsigned digit) {
    if (filtered_.empty() || first_ >= filtered_.size()) return;
    const auto base = history_.entries()[filtered_[first_]].id;
    if (numberBase_ != base) digits_.clear();
    numberBase_ = base; KillTimer(window_, TIMER_NUMBER); pending_ = 0;
    const auto next = digits_ + static_cast<wchar_t>(L'0' + digit);
    auto parse = [](const std::wstring& text) -> std::size_t {
        std::size_t value = 0; for (wchar_t c : text) { if (value > 1000) return 0; value = value * 10 + static_cast<std::size_t>(c - L'0'); } return value;
    };
    std::size_t number = parse(next);
    if (!number || number > filtered_.size() - first_) { number = digit; digits_.clear(); }
    if (!number || number > filtered_.size() - first_) return;
    digits_ = digits_.empty() ? std::to_wstring(number) : next;
    pending_ = history_.entries()[filtered_[first_ + number - 1]].id;
    selected_ = pending_; SetFocus(window_); InvalidateRect(window_, nullptr, FALSE);
    if (number <= (filtered_.size() - first_) / 10) SetTimer(window_, TIMER_NUMBER, 350, nullptr);
    else finishPending();
}
void Application::handleKey(UINT key, bool down, bool fromEdit, LPARAM eventInfo) {
    if (key == VK_CONTROL) {
        numbers_ = down;
        if (!down) { finishPending(); digits_.clear(); numberBase_ = 0; }
        if (shown_) InvalidateRect(window_, nullptr, FALSE);
        return;
    }
    if (!down) return;
    const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
    const bool alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
    if (ctrl && !alt) {
        if (key == 'F') { cancelPending(); SetFocus(search_); SendMessageW(search_, EM_SETSEL, 0, -1); return; }
        if ((key >= '0' && key <= '9') || (key >= VK_NUMPAD0 && key <= VK_NUMPAD9)) {
            if ((eventInfo & (1LL << 30)) == 0) selectNumber(key >= VK_NUMPAD0 ? key - VK_NUMPAD0 : key - '0');
            return;
        }
        if (key == VK_BACK && !fromEdit) { cancelPending(); removeSelected(); return; }
    }
    cancelPending();
    if (key == VK_ESCAPE) { hideHistory(); return; }
    if (key == VK_RETURN) {
        if (fromEdit) {
            if (!filtered_.empty()) { selected_ = history_.entries()[filtered_.front()].id; first_ = 0; SetFocus(window_); InvalidateRect(window_, nullptr, FALSE); }
        } else if (selected_) restore(selected_);
        return;
    }
    if (fromEdit || ctrl || alt) return;
    if (key == VK_LEFT || key == VK_UP) moveSelection(-1);
    else if (key == VK_RIGHT || key == VK_DOWN) moveSelection(1);
    else if (key == VK_DELETE || key == VK_BACK) removeSelected();
}

void Application::paint() {
    PAINTSTRUCT paint{}; HDC target = BeginPaint(window_, &paint);
    RECT bounds{}; GetClientRect(window_, &bounds);
    const int width = bounds.right, height = bounds.bottom;
    if (width <= 0 || height <= 0) { EndPaint(window_, &paint); return; }
    HDC dc = CreateCompatibleDC(target); HBITMAP bitmap = CreateCompatibleBitmap(target, width, height);
    if (!dc || !bitmap) { if (bitmap) DeleteObject(bitmap); if (dc) DeleteDC(dc); EndPaint(window_, &paint); return; }
    HGDIOBJ oldBitmap = SelectObject(dc, bitmap);
    const auto p = palette();
    HBRUSH canvas = CreateSolidBrush(p.canvas); FillRect(dc, &bounds, canvas); DeleteObject(canvas);
    RECT header{0, 0, width, scale(headerHeight)}; HBRUSH headerBrush = CreateSolidBrush(p.header); FillRect(dc, &header, headerBrush); DeleteObject(headerBrush);
    SetBkMode(dc, TRANSPARENT); SetTextColor(dc, p.text);
    if (font_) SelectObject(dc, font_);
    int top = scale(headerHeight + 12);
    if (!storageError_.empty() || !notice_.empty()) {
        RECT warning{scale(18), top - scale(4), width - scale(18), top + scale(18)};
        SetTextColor(dc, RGB(194, 91, 40));
        const auto& message = !storageError_.empty() ? storageError_ : notice_;
        DrawTextW(dc, message.c_str(), -1, &warning, DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
        SetTextColor(dc, p.text); top += scale(24);
    }
    if (filtered_.empty()) {
        RECT empty{0, top, width, height};
        const wchar_t* text = history_.entries().empty() ? L"还没有剪贴板历史" : L"没有匹配的记录";
        DrawTextW(dc, text, -1, &empty, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    } else {
        Gdiplus::Graphics graphics(dc); graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
        const int bottom = height - scale(12);
        const int step = scale(cardWidth + cardGap);
        for (std::size_t i = first_; i < filtered_.size(); ++i) {
            const int left = scale(edge) + static_cast<int>(i - first_) * step;
            if (left >= width) break;
            const Entry& entry = history_.entries()[filtered_[i]];
            const int cardW = scale(cardWidth);
            Gdiplus::RectF card(static_cast<float>(left), static_cast<float>(top), static_cast<float>(cardW), static_cast<float>(std::max(1, bottom - top)));
            const bool selected = entry.id == selected_;
            roundedRect(graphics, card, static_cast<float>(scale(10)), selected ? p.selected : p.card, selected ? p.selectedBorder : p.border, selected ? 1.5f : 1.0f);
            RECT type{left + scale(12), top + scale(10), left + scale(90), top + scale(28)};
            if (smallFont_) SelectObject(dc, smallFont_);
            SetTextColor(dc, p.secondary);
            const auto kind = kindName(entry.kind);
            DrawTextW(dc, kind.c_str(), -1, &type, DT_SINGLELINE | DT_NOPREFIX);
            if (numbers_) {
                const auto label = std::to_wstring(i - first_ + 1);
                RECT badge{left + cardW - scale(46), top + scale(8), left + cardW - scale(12), top + scale(28)};
                SetTextColor(dc, p.accent); DrawTextW(dc, label.c_str(), -1, &badge, DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX);
            } else {
                const auto age = relativeTime(entry.time);
                RECT date{left + scale(80), top + scale(10), left + cardW - scale(12), top + scale(28)};
                DrawTextW(dc, age.c_str(), -1, &date, DT_RIGHT | DT_SINGLELINE | DT_NOPREFIX);
            }
            SetTextColor(dc, p.text); if (font_) SelectObject(dc, font_);
            int contentTop = top + scale(38);
            std::shared_ptr<Gdiplus::Bitmap> image;
            if (hasPreview(entry)) {
                auto found = previewCache_.find(entry.id);
                if (found != previewCache_.end()) image = found->second;
                else if (previews_) previews_->request(entry);
            }
            if (image) {
                if (entry.kind != Kind::Image) {
                    RECT text{left + scale(12), contentTop, left + cardW - scale(12), contentTop + scale(24)};
                    DrawTextW(dc, entry.title.c_str(), -1, &text, DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
                    contentTop += scale(26);
                }
                const float availableWidth = static_cast<float>(cardW - scale(24));
                const float availableHeight = static_cast<float>(std::max(1, bottom - scale(12) - contentTop));
                const float factor = std::min(availableWidth / image->GetWidth(), availableHeight / image->GetHeight());
                const float imageW = image->GetWidth() * factor, imageH = image->GetHeight() * factor;
                graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
                graphics.DrawImage(image.get(), Gdiplus::RectF(left + scale(12) + (availableWidth - imageW) / 2, contentTop + (availableHeight - imageH) / 2, imageW, imageH));
            } else {
                RECT text{left + scale(12), contentTop, left + cardW - scale(12), bottom - scale(12)};
                DrawTextW(dc, entry.title.c_str(), -1, &text, DT_WORDBREAK | DT_END_ELLIPSIS | DT_NOPREFIX);
            }
        }
    }
    BitBlt(target, 0, 0, width, height, dc, 0, 0, SRCCOPY);
    SelectObject(dc, oldBitmap); DeleteObject(bitmap); DeleteDC(dc); EndPaint(window_, &paint);
}

INT_PTR CALLBACK Application::hotkeyProc(HWND dialog, UINT message, WPARAM wParam, LPARAM lParam) {
    auto* self = reinterpret_cast<Application*>(GetWindowLongPtrW(dialog, GWLP_USERDATA));
    if (message == WM_INITDIALOG) {
        self = reinterpret_cast<Application*>(lParam); SetWindowLongPtrW(dialog, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        WORD flags = 0;
        if (self->settings_.modifiers & MOD_CONTROL) flags |= HOTKEYF_CONTROL;
        if (self->settings_.modifiers & MOD_ALT) flags |= HOTKEYF_ALT;
        if (self->settings_.modifiers & MOD_SHIFT) flags |= HOTKEYF_SHIFT;
        SendDlgItemMessageW(dialog, IDC_HOTKEY, HKM_SETHOTKEY, MAKEWORD(self->settings_.key, flags), 0);
        return TRUE;
    }
    if (message == WM_COMMAND) {
        if (LOWORD(wParam) == IDCANCEL) { EndDialog(dialog, IDCANCEL); return TRUE; }
        if (LOWORD(wParam) == IDOK) {
            const auto value = static_cast<WORD>(SendDlgItemMessageW(dialog, IDC_HOTKEY, HKM_GETHOTKEY, 0, 0));
            const auto key = LOBYTE(value), flags = HIBYTE(value);
            UINT mods = 0;
            if (flags & HOTKEYF_CONTROL) mods |= MOD_CONTROL;
            if (flags & HOTKEYF_ALT) mods |= MOD_ALT;
            if (flags & HOTKEYF_SHIFT) mods |= MOD_SHIFT;
            if (!key || !(mods & (MOD_CONTROL | MOD_ALT))) { MessageBoxW(dialog, L"请使用包含 Ctrl 或 Alt 的组合键。", L"快捷键设置", MB_OK | MB_ICONINFORMATION); return TRUE; }
            if (self->updateHotkey({key, mods})) EndDialog(dialog, IDOK);
            return TRUE;
        }
    }
    return FALSE;
}
void Application::configureHotkey() {
    DialogBoxParamW(instance_, MAKEINTRESOURCEW(IDD_HOTKEY), window_, hotkeyProc, reinterpret_cast<LPARAM>(this));
}
bool Application::updateHotkey(platform::Settings value) {
    if (hotkeyRegistered_ && settings_.key == value.key && settings_.modifiers == value.modifiers) return true;
    const int newId = hotkeyId_ == 1 ? 2 : 1;
    if (!RegisterHotKey(window_, newId, value.modifiers | MOD_NOREPEAT, value.key)) {
        MessageBoxW(window_, L"该快捷键无法注册，可能已被其他应用占用；原快捷键保持不变。", L"快捷键设置", MB_OK | MB_ICONWARNING); return false;
    }
    if (!platform::saveSettings(value)) {
        UnregisterHotKey(window_, newId);
        platform::saveSettings(settings_);
        MessageBoxW(window_, L"无法保存快捷键设置；原快捷键保持不变。", L"快捷键设置", MB_OK | MB_ICONWARNING); return false;
    }
    if (hotkeyRegistered_) UnregisterHotKey(window_, hotkeyId_);
    hotkeyId_ = newId; hotkeyRegistered_ = true; settings_ = value; return true;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int showCommand) {
    HANDLE mutex = CreateMutexW(nullptr, TRUE, instanceMutex);
    if (!mutex) return 1;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND existing = FindWindowW(windowClass, nullptr)) PostMessageW(existing, WM_SHOW_HISTORY, 0, 0);
        CloseHandle(mutex); return 0;
    }
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) { CloseHandle(mutex); return 1; }
    int result = 0;
    {
        Application application(instance);
        result = application.run(showCommand);
    }
    Gdiplus::GdiplusShutdown(token);
    ReleaseMutex(mutex); CloseHandle(mutex); return result;
}
