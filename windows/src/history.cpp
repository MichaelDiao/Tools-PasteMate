#include "history.hpp"

#include <algorithm>
#include <cwctype>
#include <limits>
#include <set>
#include <sstream>

namespace pastemate {
std::size_t Entry::bytes() const {
    std::size_t result = 0;
    for (const auto& format : formats) {
        if (format.data.size() > std::numeric_limits<std::size_t>::max() - result) return std::numeric_limits<std::size_t>::max();
        result += format.data.size();
    }
    return result;
}

static bool valid(const Entry& entry) {
    if (!entry.id || entry.formats.empty() || entry.formats.size() > 16 || entry.bytes() == 0 || entry.bytes() > History::max_entry_bytes) return false;
    std::set<std::string> names;
    for (const auto& format : entry.formats) {
        if (format.name.empty() || format.name.size() > 128 || format.data.empty() || !names.insert(format.name).second) return false;
    }
    return true;
}

bool History::add(Entry entry) {
    if (!valid(entry)) return false;
    std::sort(entry.formats.begin(), entry.formats.end(), [](const Representation& a, const Representation& b) { return a.name < b.name; });
    auto existing = std::find_if(entries_.begin(), entries_.end(), [&](const Entry& other) { return other.formats == entry.formats; });
    if (existing != entries_.end()) {
        entry.id = existing->id;
        entries_.erase(existing);
    } else if (std::any_of(entries_.begin(), entries_.end(), [&](const Entry& other) { return other.id == entry.id; })) {
        return false;
    }
    entries_.insert(entries_.begin(), std::move(entry));
    trim();
    return true;
}

bool History::promote(std::uint64_t id, std::uint64_t time) {
    auto existing = std::find_if(entries_.begin(), entries_.end(), [&](const Entry& entry) { return entry.id == id; });
    if (existing == entries_.end()) return false;
    Entry entry = std::move(*existing);
    entries_.erase(existing);
    entry.time = time;
    entries_.insert(entries_.begin(), std::move(entry));
    return true;
}

bool History::erase(std::uint64_t id) {
    auto existing = std::find_if(entries_.begin(), entries_.end(), [&](const Entry& entry) { return entry.id == id; });
    if (existing == entries_.end()) return false;
    entries_.erase(existing);
    return true;
}

static std::wstring fold(const std::wstring& text) {
    std::wstring result;
    result.reserve(text.size());
    for (wchar_t c : text) result.push_back(static_cast<wchar_t>(std::towlower(c)));
    return result;
}

std::vector<std::size_t> History::filtered(const std::wstring& query) const {
    std::vector<std::wstring> terms;
    std::wistringstream input(query);
    std::wstring word;
    while (input >> word) terms.push_back(fold(word));
    std::vector<std::size_t> result;
    for (std::size_t i = 0; i < entries_.size(); ++i) {
        if (terms.empty()) { result.push_back(i); continue; }
        const auto haystack = fold(entries_[i].search);
        if (std::all_of(terms.begin(), terms.end(), [&](const std::wstring& term) { return haystack.find(term) != std::wstring::npos; })) result.push_back(i);
    }
    return result;
}

bool History::load(std::vector<Entry> entries) {
    if (entries.size() > max_entries) return false;
    std::size_t total = 0;
    std::set<std::uint64_t> ids;
    for (auto& entry : entries) {
        if (!valid(entry) || !ids.insert(entry.id).second) return false;
        if (entry.bytes() > max_total_bytes - total) return false;
        total += entry.bytes();
        std::sort(entry.formats.begin(), entry.formats.end(), [](const Representation& a, const Representation& b) { return a.name < b.name; });
    }
    entries_ = std::move(entries);
    return true;
}

void History::trim() {
    std::size_t bytes = 0;
    std::size_t keep = 0;
    for (const auto& entry : entries_) {
        if (keep == max_entries || entry.bytes() > max_total_bytes - bytes) break;
        bytes += entry.bytes();
        ++keep;
    }
    entries_.resize(keep);
}

static void put32(Bytes& out, std::uint32_t value) {
    for (unsigned i = 0; i < 4; ++i) out.push_back(static_cast<std::uint8_t>(value >> (i * 8)));
}
static void put64(Bytes& out, std::uint64_t value) {
    for (unsigned i = 0; i < 8; ++i) out.push_back(static_cast<std::uint8_t>(value >> (i * 8)));
}
static std::uint32_t crc32(const Bytes& bytes, std::size_t length) {
    std::uint32_t crc = 0xffffffffu;
    for (std::size_t i = 0; i < length; ++i) {
        crc ^= bytes[i];
        for (unsigned bit = 0; bit < 8; ++bit) crc = (crc >> 1) ^ (0xedb88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}

Bytes encode(const History& history) {
    Bytes out = {'P','M','W','I','N','0','1',0};
    put32(out, static_cast<std::uint32_t>(history.entries().size()));
    for (const auto& entry : history.entries()) {
        put64(out, entry.id); put64(out, entry.time); put32(out, static_cast<std::uint32_t>(entry.formats.size()));
        for (const auto& format : entry.formats) {
            put32(out, static_cast<std::uint32_t>(format.name.size()));
            put32(out, static_cast<std::uint32_t>(format.data.size()));
            out.insert(out.end(), format.name.begin(), format.name.end());
            out.insert(out.end(), format.data.begin(), format.data.end());
        }
    }
    put32(out, crc32(out, out.size()));
    return out;
}

class Reader {
public:
    Reader(const Bytes& bytes, std::size_t size) : bytes_(bytes), end_(size) {}
    bool read32(std::uint32_t& value) {
        if (end_ - pos_ < 4) return false;
        value = 0; for (unsigned i = 0; i < 4; ++i) value |= static_cast<std::uint32_t>(bytes_[pos_++]) << (i * 8);
        return true;
    }
    bool read64(std::uint64_t& value) {
        if (end_ - pos_ < 8) return false;
        value = 0; for (unsigned i = 0; i < 8; ++i) value |= static_cast<std::uint64_t>(bytes_[pos_++]) << (i * 8);
        return true;
    }
    bool readBytes(std::size_t size, Bytes& output) {
        if (size > end_ - pos_) return false;
        output.assign(bytes_.begin() + pos_, bytes_.begin() + pos_ + size); pos_ += size;
        return true;
    }
    bool readName(std::size_t size, std::string& output) {
        if (size > end_ - pos_) return false;
        output.assign(bytes_.begin() + pos_, bytes_.begin() + pos_ + size); pos_ += size;
        return true;
    }
    bool done() const { return pos_ == end_; }
private:
    const Bytes& bytes_;
    std::size_t end_;
    std::size_t pos_ = 0;
};

bool decode(const Bytes& bytes, std::vector<Entry>& entries) {
    static const std::uint8_t magic[] = {'P','M','W','I','N','0','1',0};
    constexpr std::size_t max_encoded = History::max_total_bytes + History::max_entries * 16 * 144 + 4096;
    if (bytes.size() < 16 || bytes.size() > max_encoded || !std::equal(std::begin(magic), std::end(magic), bytes.begin())) return false;
    const auto end = bytes.size() - 4;
    std::uint32_t expected = 0;
    for (unsigned i = 0; i < 4; ++i) expected |= static_cast<std::uint32_t>(bytes[end + i]) << (i * 8);
    if (crc32(bytes, end) != expected) return false;
    Reader reader(bytes, end);
    Bytes header;
    std::uint32_t count = 0;
    if (!reader.readBytes(8, header) || !reader.read32(count) || count > History::max_entries) return false;
    std::vector<Entry> result;
    result.reserve(count);
    std::size_t total = 0;
    for (std::uint32_t i = 0; i < count; ++i) {
        Entry entry;
        std::uint32_t formatCount = 0;
        if (!reader.read64(entry.id) || !reader.read64(entry.time) || !reader.read32(formatCount) || formatCount == 0 || formatCount > 16) return false;
        std::size_t entryBytes = 0;
        for (std::uint32_t j = 0; j < formatCount; ++j) {
            std::uint32_t nameLength = 0, dataLength = 0;
            if (!reader.read32(nameLength) || !reader.read32(dataLength) || nameLength == 0 || nameLength > 128 || dataLength == 0 || dataLength > History::max_entry_bytes - entryBytes || dataLength > History::max_total_bytes - total) return false;
            Representation format;
            if (!reader.readName(nameLength, format.name) || !reader.readBytes(dataLength, format.data)) return false;
            entryBytes += dataLength; total += dataLength;
            entry.formats.push_back(std::move(format));
        }
        if (!valid(entry)) return false;
        result.push_back(std::move(entry));
    }
    if (!reader.done()) return false;
    History validated;
    if (!validated.load(result)) return false;
    entries = std::move(result);
    return true;
}
}
