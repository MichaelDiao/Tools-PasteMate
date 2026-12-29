#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace pastemate {
using Bytes = std::vector<std::uint8_t>;

struct Representation {
    std::string name;
    Bytes data;
    bool operator==(const Representation& other) const { return name == other.name && data == other.data; }
};

enum class Kind { Text, Image, Files, RichText };

struct Entry {
    std::uint64_t id = 0;
    std::uint64_t time = 0;
    std::vector<Representation> formats;
    std::wstring title;
    std::wstring search;
    Kind kind = Kind::Text;
    std::size_t bytes() const;
};

class History {
public:
    static constexpr std::size_t max_entries = 100;
    static constexpr std::size_t max_entry_bytes = 8u * 1024u * 1024u;
    static constexpr std::size_t max_total_bytes = 40u * 1024u * 1024u;

    const std::vector<Entry>& entries() const { return entries_; }
    bool add(Entry entry);
    bool promote(std::uint64_t id, std::uint64_t time);
    bool erase(std::uint64_t id);
    std::vector<std::size_t> filtered(const std::wstring& query) const;
    bool load(std::vector<Entry> entries);

private:
    std::vector<Entry> entries_;
    void trim();
};

Bytes encode(const History& history);
bool decode(const Bytes& bytes, std::vector<Entry>& entries);
}
