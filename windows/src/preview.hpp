#pragma once
#include "platform.hpp"
#include <gdiplus.h>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <set>
#include <thread>

namespace pastemate {
constexpr UINT WM_PASTEMATE_PREVIEW = WM_APP + 4;
struct PreviewResult {
    std::uint64_t id;
    std::shared_ptr<Gdiplus::Bitmap> bitmap;
};

class PreviewWorker {
public:
    explicit PreviewWorker(HWND window);
    ~PreviewWorker();
    void request(const Entry& entry);
private:
    void run();
    HWND window_;
    std::mutex mutex_;
    std::condition_variable condition_;
    std::deque<Entry> queue_;
    std::set<std::uint64_t> pending_;
    bool stopping_ = false;
    std::thread thread_;
};
}
