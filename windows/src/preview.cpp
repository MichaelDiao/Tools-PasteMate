#include "preview.hpp"
#include <objidl.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cwctype>
#include <limits>

namespace pastemate {
namespace {
const Representation* find(const Entry& entry, const char* name) {
    auto it = std::find_if(entry.formats.begin(), entry.formats.end(), [&](const Representation& value) { return value.name == name; });
    return it == entry.formats.end() ? nullptr : &*it;
}
std::shared_ptr<Gdiplus::Bitmap> thumbnail(Gdiplus::Image& image) {
    if (image.GetLastStatus() != Gdiplus::Ok) return {};
    const UINT width = image.GetWidth(), height = image.GetHeight();
    if (!width || !height || width > 32768 || height > 32768 || static_cast<std::uint64_t>(width) * height > 64000000) return {};
    const double scale = std::min(1.0, 600.0 / static_cast<double>(std::max(width, height)));
    const UINT targetWidth = std::max<UINT>(1, static_cast<UINT>(std::round(width * scale)));
    const UINT targetHeight = std::max<UINT>(1, static_cast<UINT>(std::round(height * scale)));
    auto result = std::make_shared<Gdiplus::Bitmap>(targetWidth, targetHeight, PixelFormat32bppARGB);
    if (result->GetLastStatus() != Gdiplus::Ok) return {};
    Gdiplus::Graphics graphics(result.get());
    graphics.SetCompositingMode(Gdiplus::CompositingModeSourceCopy);
    graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    if (graphics.DrawImage(&image, 0, 0, targetWidth, targetHeight) != Gdiplus::Ok) return {};
    return result;
}
std::shared_ptr<Gdiplus::Bitmap> fromBytes(const Bytes& bytes) {
    if (bytes.empty()) return {};
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
    if (!memory) return {};
    void* target = GlobalLock(memory);
    if (!target) { GlobalFree(memory); return {}; }
    std::memcpy(target, bytes.data(), bytes.size()); GlobalUnlock(memory);
    IStream* stream = nullptr;
    if (FAILED(CreateStreamOnHGlobal(memory, TRUE, &stream))) { GlobalFree(memory); return {}; }
    std::shared_ptr<Gdiplus::Bitmap> result;
    {
        std::unique_ptr<Gdiplus::Image> source(Gdiplus::Image::FromStream(stream, FALSE));
        if (source) result = thumbnail(*source);
    }
    stream->Release();
    return result;
}
Bytes dibToBmp(const Bytes& dib) {
    if (dib.size() < sizeof(BITMAPINFOHEADER)) return {};
    BITMAPINFOHEADER header{};
    std::memcpy(&header, dib.data(), sizeof(header));
    if (header.biSize < sizeof(header) || header.biSize > dib.size()) return {};
    std::size_t offset = header.biSize;
    if (header.biSize == sizeof(header) && (header.biCompression == BI_BITFIELDS || header.biCompression == 6)) offset += header.biCompression == 6 ? 16 : 12;
    if (header.biBitCount <= 8) {
        const auto count = header.biClrUsed ? header.biClrUsed : (1u << header.biBitCount);
        if (count > 256) return {};
        offset += count * sizeof(RGBQUAD);
    } else if (header.biClrUsed) {
        if (header.biClrUsed > 256) return {};
        offset += header.biClrUsed * sizeof(RGBQUAD);
    }
    if (offset > dib.size() || dib.size() > std::numeric_limits<DWORD>::max() - sizeof(BITMAPFILEHEADER)) return {};
    BITMAPFILEHEADER file{};
    file.bfType = 0x4d42;
    file.bfSize = static_cast<DWORD>(sizeof(file) + dib.size());
    file.bfOffBits = static_cast<DWORD>(sizeof(file) + offset);
    Bytes result(sizeof(file) + dib.size());
    std::memcpy(result.data(), &file, sizeof(file));
    std::memcpy(result.data() + sizeof(file), dib.data(), dib.size());
    return result;
}
std::shared_ptr<Gdiplus::Bitmap> load(const Entry& entry) {
    if (const auto* png = find(entry, "PNG")) if (auto result = fromBytes(png->data)) return result;
    for (const auto* name : {"CF_DIBV5", "CF_DIB"}) {
        if (const auto* dib = find(entry, name)) if (auto result = fromBytes(dibToBmp(dib->data))) return result;
    }
    for (const auto& path : platform::filePaths(entry)) {
        if (path.size() > 1 && path[0] == L'\\' && path[1] == L'\\') continue;
        const auto dot = path.find_last_of(L'.');
        if (dot == std::wstring::npos) continue;
        std::wstring extension = path.substr(dot);
        std::transform(extension.begin(), extension.end(), extension.begin(), [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
        if (extension != L".png" && extension != L".jpg" && extension != L".jpeg" && extension != L".bmp" && extension != L".gif" && extension != L".tif" && extension != L".tiff") continue;
        std::unique_ptr<Gdiplus::Image> image(Gdiplus::Image::FromFile(path.c_str(), FALSE));
        if (image) if (auto result = thumbnail(*image)) return result;
    }
    return {};
}
}

PreviewWorker::PreviewWorker(HWND window) : window_(window), thread_(&PreviewWorker::run, this) {}
PreviewWorker::~PreviewWorker() {
    { std::lock_guard<std::mutex> lock(mutex_); stopping_ = true; queue_.clear(); }
    condition_.notify_one();
    if (thread_.joinable()) thread_.join();
}
void PreviewWorker::request(const Entry& entry) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (stopping_ || !pending_.insert(entry.id).second) return;
    queue_.push_back(entry);
    condition_.notify_one();
}
void PreviewWorker::run() {
    const HRESULT initialized = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    for (;;) {
        Entry entry;
        {
            std::unique_lock<std::mutex> lock(mutex_);
            condition_.wait(lock, [&] { return stopping_ || !queue_.empty(); });
            if (stopping_) break;
            entry = std::move(queue_.front()); queue_.pop_front();
        }
        auto result = std::make_unique<PreviewResult>();
        result->id = entry.id;
        result->bitmap = load(entry);
        if (PostMessageW(window_, WM_PASTEMATE_PREVIEW, 0, reinterpret_cast<LPARAM>(result.get()))) result.release();
        { std::lock_guard<std::mutex> lock(mutex_); pending_.erase(entry.id); }
    }
    if (SUCCEEDED(initialized)) CoUninitialize();
}
}
