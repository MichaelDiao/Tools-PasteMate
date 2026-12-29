#include "../src/history.hpp"
#include <cstdlib>
#include <iostream>
using namespace pastemate;
static int checks = 0;
static void require(bool value, const char* message) { if (!value) { std::cerr << "FAIL: " << message << '\n'; std::exit(1); } ++checks; }
static Entry entry(std::uint64_t id, const std::string& value, const std::wstring& text) {
    Entry e; e.id = id; e.time = id; e.title = text; e.search = text;
    e.formats = {{"CF_UNICODETEXT", Bytes(value.begin(), value.end())}}; return e;
}
int main() {
    History h;
    auto a = entry(1, "alpha", L"你好 Alpha"), b = entry(2, "beta", L"Beta 文件");
    require(h.add(a) && h.add(b), "add entries");
    require(h.filtered(L"alpha 你好").size() == 1 && h.filtered(L"absent").empty(), "search all terms");
    require(h.promote(1, 99), "restore promotes");
    require(h.entries()[0].id == 1 && h.entries()[0].time == 99 && h.entries()[1].id == 2, "promotion preserves identity");
    auto duplicated = entry(9, "beta", L"Beta 文件");
    require(h.add(duplicated) && h.entries()[0].id == 2 && h.entries().size() == 2, "dedup keeps identity");
    auto bytes = encode(h); std::vector<Entry> decoded;
    require(decode(bytes, decoded) && decoded.size() == 2 && decoded[0].formats == h.entries()[0].formats, "storage round trip");
    auto damaged = bytes; damaged[10] ^= 1;
    require(!decode(damaged, decoded), "checksum protects damaged history");
    bytes.pop_back(); require(!decode(bytes, decoded), "truncation rejected");
    require(h.erase(2) && !h.erase(123) && h.entries().size() == 1, "delete item");
    History count;
    for (std::uint64_t i = 1; i <= 101; ++i) require(count.add(entry(i, std::to_string(i), L"x")), "insert item");
    require(count.entries().size() == 100 && count.entries().back().id == 2, "count limit");
    Entry huge = entry(999, "x", L"x"); huge.formats[0].data.resize(History::max_entry_bytes + 1);
    require(!count.add(huge), "entry size limit");
    History total;
    for (std::uint64_t i = 1; i <= 6; ++i) { Entry e = entry(i, std::to_string(i), L"x"); e.formats[0].data.resize(History::max_entry_bytes, static_cast<std::uint8_t>(i)); require(total.add(std::move(e)), "add large item"); }
    require(total.entries().size() == 5, "total size limit");
    std::cout << "PASS: " << checks << " Windows history core checks\n";
}
