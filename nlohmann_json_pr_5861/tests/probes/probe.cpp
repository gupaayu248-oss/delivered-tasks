// Deterministic probe for nlohmann::json flatten()/unflatten()/diff()/patch(): public API only.
// Compiled once per document type (-DPROBE_KIND=1 json, 2 ordered_json, 3 custom string type) to keep the compiler small.
// Modes: smoke | sem <name> | repeat <k> | op <operation> <shape> <n> <kind> <mutation-rate> <run|skip>
// The measured region is the function probe_region (callgrind --toggle-collect), inputs are built outside of it.
#include <nlohmann/json.hpp>
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <vector>

using json = nlohmann::json;
using ojson = nlohmann::ordered_json;

namespace
{
template<class T>
struct custom_alloc : std::allocator<T>
{
    template<class U> struct rebind
    {
        using other = custom_alloc<U>;
    };
    custom_alloc() = default;
    template<class U> custom_alloc(const custom_alloc<U>& /*unused*/) noexcept {}
};
template<class T, class U> bool operator==(const custom_alloc<T>&, const custom_alloc<U>&) noexcept
{
    return true;
}
template<class T, class U> bool operator!=(const custom_alloc<T>&, const custom_alloc<U>&) noexcept
{
    return false;
}
using cstring_t = std::basic_string<char, std::char_traits<char>, custom_alloc<char>>;
using cjson = nlohmann::basic_json<std::map, std::vector, cstring_t>;
#ifndef PROBE_KIND
#define PROBE_KIND 1
#endif
// PROBE_PART 1: measured operations, repeat and smoke; PROBE_PART 2: semantic probes
#ifndef PROBE_PART
#define PROBE_PART 1
#endif
#if PROBE_KIND == 1
using PJ = json;
#elif PROBE_KIND == 2
using PJ = ojson;
#else
using PJ = cjson;
#endif

struct lcg
{
    std::uint64_t s;
    explicit lcg(std::uint64_t seed) : s(seed * 2862933555777941757ULL + 3037000493ULL) {}
    std::uint32_t next()
    {
        s = s * 6364136223846793005ULL + 1442695040888963407ULL;
        return static_cast<std::uint32_t>(s >> 33);
    }
    std::uint32_t below(std::uint32_t n)
    {
        return next() % n;
    }
};

struct hasher
{
    std::uint64_t h = 1469598103934665603ULL;
    void add(const std::string& s)
    {
        for (const unsigned char c : s)
        {
            h = (h ^ c) * 1099511628211ULL;
        }
        h = (h ^ 0xFFU) * 1099511628211ULL;
    }
    std::string hex() const
    {
        char buf[32];
        std::snprintf(buf, sizeof(buf), "%016llx", static_cast<unsigned long long>(h));
        return buf;
    }
};

template<class J>
std::string dump_of(const J& j)
{
    const auto d = j.dump();
    return std::string(d.data(), d.size());
}

template<class F>
std::string guard(F f)
{
    try
    {
        return "V" + f();
    }
    catch (const nlohmann::detail::exception& e)
    {
        return "E" + std::to_string(e.id) + ":" + e.what();
    }
    catch (const std::exception& e)
    {
        return std::string("S:") + e.what();
    }
}

template<class J>
typename J::string_t K(const std::string& s)
{
    return typename J::string_t(s.begin(), s.end());
}

template<class J>
J parse_j(const std::string& s)
{
    return J::parse(s);
}

// ------------------------------------------------------------------ documents
template<class J>
J record(int i)
{
    J o = J::object();
    o["id"] = i;
    o["name"] = "item" + std::to_string(i);
    o["tags"] = J::array({"a", "b", "c"});
    o["pos"] = {{"x", i * 1.5}, {"y", i * 2}};
    o["ok"] = (i % 3 == 0);
    o["none"] = nullptr;
    J list = J::array();
    for (int k = 0; k < 4; ++k)
    {
        J e = J::object();
        e["v"] = k + i;
        e["w"] = "s" + std::to_string(k);
        list.push_back(e);
    }
    o["list"] = list;
    return o;
}

template<class J>
J build(const std::string& shape, int n)
{
    J j;
    if (shape == "rec")
    {
        j = J::object();
        for (int i = 0; i < n; ++i)
        {
            j[K<J>("k" + std::to_string(i))] = record<J>(i);
        }
    }
    else if (shape == "wide")
    {
        j = J::object();
        for (int i = 0; i < n; ++i)
        {
            j[K<J>("key_" + std::to_string(i * 7919 % 100003))] = "value " + std::to_string(i);
        }
    }
    else if (shape == "arr")
    {
        j = J::array();
        for (int i = 0; i < n; ++i)
        {
            j.push_back(i % 5 == 0 ? record<J>(i) : J(i * 3));
        }
    }
    else if (shape == "esc")
    {
        j = J::object();
        for (int i = 0; i < n; ++i)
        {
            J o = J::object();
            o[K<J>("a/b~" + std::to_string(i))] = i;
            o["~1x"] = "t" + std::to_string(i);
            o["p/q"] = J::array({i, "~", "/"});
            j[K<J>("m~" + std::to_string(i) + "/n")] = o;
        }
    }
    else if (shape == "deep")
    {
        j = J::object();
        J* cur = &j;
        for (int i = 0; i < n; ++i)
        {
            (*cur)[K<J>("lvl" + std::to_string(i))] = (i % 3 == 2) ? J::array({1, J::object(), 3}) : J::object({{"s", i}});
            cur = &(*cur)[K<J>("lvl" + std::to_string(i))];
            if (cur->is_array())
            {
                cur = &(*cur)[1];
            }
        }
        *cur = "leaf";
    }
    else if (shape == "chains")
    {
        j = J::object();
        for (int i = 0; i < n; ++i)
        {
            J cur = "leaf" + std::to_string(i);
            for (int l = 23; l >= 0; --l)
            {
                if (l % 4 == 3)
                {
                    cur = J::array({l, cur});
                }
                else
                {
                    J o = J::object();
                    o["next"] = cur;
                    o["s"] = l;
                    cur = o;
                }
            }
            j[K<J>("c" + std::to_string(i))] = cur;
        }
    }
    else if (shape == "grid")
    {
        j = J::array();
        for (int r = 0; r < n; ++r)
        {
            J row = J::array();
            for (int c = 0; c < 9; ++c)
            {
                row.push_back(r * 10 + c);
            }
            j.push_back(row);
        }
    }
    return j;
}

template<class J>
void mutate(J& j, lcg& g, std::uint32_t rate)
{
    if (j.is_object())
    {
        std::vector<typename J::string_t> keys;
        for (auto it = j.begin(); it != j.end(); ++it)
        {
            keys.push_back(it.key());
        }
        for (const auto& k : keys)
        {
            if (g.below(rate * 3) == 0)
            {
                j.erase(k);
            }
            else
            {
                mutate(j[k], g, rate);
            }
        }
        if (g.below(rate) == 0)
        {
            j[K<J>("added" + std::to_string(g.below(1000)))] = J::object({{"n", 1}});
        }
    }
    else if (j.is_array())
    {
        for (std::size_t i = 0; i < j.size(); ++i)
        {
            mutate(j[i], g, rate);
        }
        if (g.below(rate * 2) == 0 && !j.empty())
        {
            j.erase(j.size() - 1);
        }
        if (g.below(rate * 2) == 0)
        {
            j.push_back(g.below(100));
            j.push_back("tail");
        }
    }
    else if (g.below(rate) == 0)
    {
        if (j.is_string())
        {
            j = j.template get_ref<const typename J::string_t&>() + "!";
        }
        else if (j.is_boolean())
        {
            j = !j.template get<bool>();
        }
        else if (j.is_null())
        {
            j = 5;
        }
        else
        {
            j = 90000 + static_cast<int>(g.below(10));
        }
    }
}

template<class J>
J mutated(const J& doc, std::uint32_t rate, bool reorder)
{
    J t = doc;
    lcg g(77 + rate);
    mutate(t, g, rate);
    if (reorder && t.is_object())
    {
        // the same members in the opposite order (only visible for ordered_json)
        std::vector<std::pair<typename J::string_t, J>> kv;
        for (auto it = t.begin(); it != t.end(); ++it)
        {
            kv.emplace_back(it.key(), it.value());
        }
        J r = J::object();
        for (auto it = kv.rbegin(); it != kv.rend(); ++it)
        {
            r[it->first] = it->second;
        }
        t = r;
    }
    return t;
}

// ------------------------------------------------------------------ measured operations
struct task
{
    void (*fn)(void*);
    void* ctx;
};

extern "C" __attribute__((noinline, used)) void probe_region(void (*fn)(void*), void* ctx)
{
    fn(ctx);
    asm volatile("" ::: "memory");
}

template<class J>
struct work
{
    J in1;
    J in2;
    J out;
    std::string op;
};

// operations that touch every leaf of doc by its JSON pointer: test, replace, remove and add it back
template<class J>
J leaf_operations(const J& doc)
{
    J ops = J::array();
    const J flat = doc.flatten();
    for (auto it = flat.begin(); it != flat.end(); ++it)
    {
        if (it.value().is_null())
        {
            continue;
        }
        J t = J::object();
        t["op"] = "test";
        t["path"] = it.key();
        t["value"] = it.value();
        ops.push_back(t);
        J r = J::object();
        r["op"] = "replace";
        r["path"] = it.key();
        r["value"] = 4242;
        ops.push_back(r);
        J d = J::object();
        d["op"] = "remove";
        d["path"] = it.key();
        ops.push_back(d);
        J a = J::object();
        a["op"] = "add";
        a["path"] = it.key();
        a["value"] = it.value();
        ops.push_back(a);
    }
    return ops;
}

template<class J>
void do_work(void* p)
{
    auto* w = static_cast<work<J>*>(p);
    if (w->op == "flatten")
    {
        w->out = w->in1.flatten();
    }
    else if (w->op == "unflatten")
    {
        w->out = w->in1.unflatten();
    }
    else if (w->op == "diff")
    {
        w->out = J::diff(w->in1, w->in2);
    }
    else if (w->op == "patch" || w->op == "patchops")
    {
        w->out = w->in1.patch(w->in2);
    }
    else if (w->op == "apply")
    {
        w->in1.patch_inplace(w->in2);
        w->out = std::move(w->in1);
    }
}

template<class J>
std::string run_op(const std::string& op, const std::string& shape, int n, std::uint32_t rate, bool reorder, bool skip)
{
    work<J> w;
    w.op = op;
    const J doc = build<J>(shape, n);
    const J target = mutated<J>(doc, rate, reorder);
    J expected;
    if (op == "flatten")
    {
        w.in1 = doc;
    }
    else if (op == "unflatten")
    {
        w.in1 = doc.flatten();
    }
    else if (op == "diff")
    {
        w.in1 = doc;
        w.in2 = target;
    }
    else if (op == "apply" || op == "patchops")
    {
        w.in1 = doc;
        w.in2 = leaf_operations<J>(doc);
    }
    else
    {
        w.in1 = doc;
        w.in2 = J::diff(doc, target);
    }
    if (skip)
    {
        return "skip";
    }
    probe_region(&do_work<J>, &w);
    std::string r = dump_of(w.out);
    if (op == "patch")
    {
        r += (w.out == target) ? "=" : "!";
    }
    if (op == "apply" || op == "patchops")
    {
        r += w.out.size() == doc.size() ? "=" : "!";
    }
    if (op == "unflatten")
    {
        r += (w.out == doc) ? "=" : "!";
    }
    return r;
}

// ------------------------------------------------------------------ semantic cases
#if PROBE_PART == 2
template<class J>
J random_value(lcg& g, int depth)
{
    static const char* const keys[] = {"a", "b", "c", "a/b", "~", "~0", "~1", "", "0", "1", "10", "01", "-", "x~y", "k k", "\xc3\xa9"};
    const std::uint32_t kind = g.below(depth > 3 ? 7 : 11);
    switch (kind)
    {
        case 0:
            return nullptr;
        case 1:
            return g.below(2) == 0;
        case 2:
            return static_cast<int>(g.below(5));
        case 3:
            return static_cast<unsigned>(g.below(5));
        case 4:
            return g.below(5) * 0.5;
        case 5:
            return J(K<J>(std::string(1, static_cast<char>('a' + g.below(3)))));
        case 6:
            return J::array();
        case 7:
        case 8:
        {
            J a = J::array();
            const std::uint32_t len = g.below(6);
            for (std::uint32_t i = 0; i < len; ++i)
            {
                a.push_back(random_value<J>(g, depth + 1));
            }
            return a;
        }
        default:
        {
            J o = J::object();
            const std::uint32_t len = g.below(6);
            for (std::uint32_t i = 0; i < len; ++i)
            {
                o[keys[g.below(16)]] = random_value<J>(g, depth + 1);
            }
            return o;
        }
    }
}

template<class J>
J near_copy(const J& v, lcg& g, int depth)
{
    if (g.below(5) == 0 && depth > 0)
    {
        return random_value<J>(g, 3);
    }
    if (v.is_object())
    {
        std::vector<std::pair<typename J::string_t, J>> kv;
        for (auto it = v.begin(); it != v.end(); ++it)
        {
            if (g.below(8) != 0)
            {
                kv.emplace_back(it.key(), near_copy<J>(it.value(), g, depth + 1));
            }
        }
        if (g.below(4) == 0)
        {
            kv.emplace_back(K<J>("new"), 1);
        }
        for (std::size_t i = kv.size(); i > 1 && g.below(3) == 0; --i)
        {
            std::swap(kv[i - 1], kv[g.below(static_cast<std::uint32_t>(i))]);
        }
        J r = J::object();
        for (const auto& e : kv)
        {
            r[e.first] = e.second;
        }
        return r;
    }
    if (v.is_array())
    {
        J r = J::array();
        for (const auto& e : v)
        {
            if (g.below(10) != 0)
            {
                r.push_back(near_copy<J>(e, g, depth + 1));
            }
        }
        while (g.below(3) == 0)
        {
            r.push_back(g.below(9));
        }
        return r;
    }
    return g.below(4) == 0 ? random_value<J>(g, 3) : v;
}

template<class J>
void sem_flatten(hasher& h)
{
    lcg g(11);
    for (int round = 0; round < 500; ++round)
    {
        const J v = random_value<J>(g, 0);
        h.add(guard([&] { return dump_of(v.flatten()); }));
        h.add(guard([&] { const auto f = v.flatten(); const auto u = f.unflatten(); return std::string(f.is_object() ? "o" : "x") + (u == v ? "=" : "!"); }));
    }
    h.add(dump_of(J(5).flatten()));
    h.add(dump_of(J::array().flatten()));
    h.add(dump_of(J::object().flatten()));
    h.add(dump_of(parse_j<J>(R"({"a":{},"b":[],"c":[{}, [], [[]]],"~/":{"~":1}})").flatten()));
}

template<class J>
void sem_unflatten(hasher& h)
{
    static const char* const pool[] = {"0", "1", "2", "a", "b", "00", "01", "a0", "0a", "~0", "~1", "", "~", "x~1y", "10", "ab"};
    lcg g(2024);
    for (int round = 0; round < 700; ++round)
    {
        J j = J::object();
        const int nkeys = 1 + static_cast<int>(g.below(9));
        for (int k = 0; k < nkeys; ++k)
        {
            std::string key;
            const int depth = static_cast<int>(g.below(7));
            if (g.below(40) == 0)
            {
                key = "x";
            }
            for (int d = 0; d < depth; ++d)
            {
                key += '/';
                key += pool[g.below(16)];
            }
            const auto kind = g.below(12);
            J v;
            if (kind < 6)
            {
                v = static_cast<int>(g.below(50));
            }
            else if (kind < 8)
            {
                v = nullptr;
            }
            else if (kind < 10)
            {
                v = "s";
            }
            else if (kind == 10)
            {
                v = J::array();
            }
            else
            {
                v = J::object({{"o", 1}});
            }
            j[K<J>(key)] = v;
        }
        const auto before = dump_of(j);
        h.add(guard([&] { return dump_of(j.unflatten()); }));
        h.add(before == dump_of(j) ? "unchanged" : "MODIFIED");
    }
    h.add(guard([&] { return dump_of(J(5).unflatten()); }));
    h.add(guard([&] { return dump_of(J::object().unflatten()); }));
}

template<class J>
void sem_diff(hasher& h)
{
    lcg g(5);
    for (int round = 0; round < 600; ++round)
    {
        const J a = random_value<J>(g, 0);
        const J b = g.below(6) == 0 ? random_value<J>(g, 0) : near_copy<J>(a, g, 0);
        const auto a_before = dump_of(a);
        const auto b_before = dump_of(b);
        const std::string d = guard([&] { return dump_of(J::diff(a, b)); });
        h.add(d);
        h.add(guard([&] { const J p = J::diff(a, b); return std::string(a.patch(p) == b ? "=" : "!"); }));
        h.add(guard([&] { return dump_of(J::diff(a, b, K<J>("/pre~1fix"))); }));
        h.add(a_before == dump_of(a) && b_before == dump_of(b) ? "unchanged" : "MODIFIED");
    }
}

template<class J>
J op_object(const std::string& op, const std::string& path, const char* value, const char* from)
{
    std::string s = "{\"op\":\"" + op + "\",\"path\":\"" + path + "\"";
    if (value != nullptr)
    {
        s += std::string(",\"value\":") + value;
    }
    if (from != nullptr)
    {
        s += std::string(",\"from\":\"") + from + "\"";
    }
    return parse_j<J>(s + "}");
}

template<class J>
void sem_patch(hasher& h)
{
    static const char* const paths[] = {"", "/a", "/a/b", "/a/0", "/a/1", "/a/2", "/a/-", "/a/01", "/a/x", "/b", "/b/0", "/b/1", "/b/2", "/b/3", "/b/-",
                                        "/b/00", "/c", "/c/d", "/e~0f", "/e~1f", "/e~2", "/e~", "/", "//", "/b/0/k", "/b/1/k", "/d/e", "/d/e/f", "a", "/a/b/c", "/-", "/0", "/b/18446744073709551615", "/b/4294967296"};
    static const char* const values[] = {"1", "null", "\"s\"", "[1,2]", "{\"k\":1}", "{}", "[]", "true", "1.5"};
    static const char* const ops[] = {"add", "remove", "replace", "test", "move", "copy"};
    const J doc = parse_j<J>(R"({"a":{"b":1,"0":[7]},"b":[{"k":1},{"k":2},3],"c":{"d":null},"e~f":1,"e/f":2,"":3,"d":{"e":{"f":1}},"0":9})");
    lcg g(31);
    for (int round = 0; round < 1100; ++round)
    {
        J patch = J::array();
        const std::uint32_t count = 1 + g.below(4);
        for (std::uint32_t i = 0; i < count; ++i)
        {
            const std::string op = ops[g.below(6)];
            const std::string path = paths[g.below(34)];
            const char* from = (op == "move" || op == "copy") ? paths[g.below(34)] : nullptr;
            const char* value = (op == "add" || op == "replace" || op == "test") ? values[g.below(9)] : (g.below(9) == 0 ? "1" : nullptr);
            patch.push_back(op_object<J>(op, path, value, from));
        }
        const auto patch_before = dump_of(patch);
        h.add(guard([&] { return dump_of(doc.patch(patch)); }));
        J inplace = doc;
        h.add(guard([&] { inplace.patch_inplace(patch); return dump_of(inplace); }));
        h.add(dump_of(inplace) == dump_of(doc) ? "same" : "changed");
        h.add(patch_before == dump_of(patch) ? "unchanged" : "MODIFIED");
    }
    // malformed patches
    static const char* const bad[] = {"5", "{}", "[1]", "[{}]", "[{\"op\":1,\"path\":\"/a\"}]", "[{\"op\":\"add\"}]", "[{\"op\":\"add\",\"path\":1,\"value\":1}]",
                                      "[{\"op\":\"add\",\"path\":\"/a\"}]", "[{\"op\":\"bogus\",\"path\":\"/a\"}]", "[{\"op\":\"move\",\"path\":\"/a\"}]",
                                      "[{\"op\":\"copy\",\"path\":\"/a\",\"from\":5}]", "[{\"op\":\"remove\",\"path\":\"/zz\"}]", "[{\"op\":\"remove\",\"path\":\"\"}]",
                                      "[{\"op\":\"test\",\"path\":\"/a/b\",\"value\":2}]", "[{\"op\":\"test\",\"path\":\"/a/b\"}]", "[{\"op\":\"add\",\"path\":\"/a/b/c\",\"value\":1}]",
                                      "[{\"op\":\"add\",\"path\":\"/b/4\",\"value\":1}]", "[{\"op\":\"add\",\"path\":\"/b/3\",\"value\":1}]", "[{\"op\":\"replace\",\"path\":\"/b/3\",\"value\":1}]",
                                      "[{\"op\":\"remove\",\"path\":\"/b/-\"}]", "[{\"op\":\"replace\",\"path\":\"/b/-\",\"value\":1}]", "[{\"op\":\"test\",\"path\":\"/b/-\",\"value\":1}]"};
    for (const char* b : bad)
    {
        const J p = parse_j<J>(b);
        h.add(guard([&] { return dump_of(doc.patch(p)); }));
        J inplace = doc;
        h.add(guard([&] { inplace.patch_inplace(p); return dump_of(inplace); }));
        h.add(dump_of(inplace) == dump_of(doc) ? "same" : "changed");
    }
    // a later error must not leave earlier operations applied
    J inplace = doc;
    const J p = parse_j<J>(R"([{"op":"add","path":"/a/new","value":1},{"op":"replace","path":"/b/0","value":0},{"op":"remove","path":"/nope"}])");
    h.add(guard([&] { inplace.patch_inplace(p); return dump_of(inplace); }));
    h.add(dump_of(inplace) == dump_of(doc) ? "same" : "changed");
    // values added by a patch are copies
    J target = J::object();
    J pv = parse_j<J>(R"([{"op":"add","path":"/x","value":{"y":[1]}},{"op":"add","path":"/x/y/-","value":2},{"op":"copy","from":"/x","path":"/z"},{"op":"add","path":"/z/y/0","value":9}])");
    const auto pv_before = dump_of(pv);
    h.add(dump_of(target.patch(pv)));
    h.add(pv_before == dump_of(pv) ? "unchanged" : "MODIFIED");
}

template<class J>
void sem_roundtrip(hasher& h)
{
    // diff and patch in both directions on larger generated documents
    for (const char* shape : {"rec", "wide", "arr", "esc", "deep", "grid"})
    {
        for (const std::uint32_t rate : {1U, 3U, 9U, 40U})
        {
            const J doc = build<J>(shape, 13);
            for (const bool reorder : {false, true})
            {
                const J target = mutated<J>(doc, rate, reorder);
                const J forward = J::diff(doc, target);
                const J backward = J::diff(target, doc);
                h.add(dump_of(forward));
                h.add(dump_of(backward));
                h.add(guard([&] { return std::string(doc.patch(forward) == target ? "=" : "!") + (target.patch(backward) == doc ? "=" : "!"); }));
                h.add(guard([&] { return dump_of(doc.flatten()); }));
                h.add(guard([&] { return std::string(doc.flatten().unflatten() == doc ? "=" : "!"); }));
            }
        }
    }
}

template<class J>
void run_semantic(const std::string& name, hasher& h)
{
    if (name == "flatten")
    {
        sem_flatten<J>(h);
    }
    else if (name == "unflatten")
    {
        sem_unflatten<J>(h);
    }
    else if (name == "diff")
    {
        sem_diff<J>(h);
    }
    else if (name == "patch")
    {
        sem_patch<J>(h);
    }
    else if (name == "roundtrip")
    {
        sem_roundtrip<J>(h);
    }
}

#endif

#if PROBE_PART == 1
// repeated use: results must not depend on earlier calls
template<class J>
std::string repeat(int k)
{
    hasher h;
    const J doc = build<J>("rec", 9);
    const J target = mutated<J>(doc, 4, false);
    J acc = doc;
    for (int i = 0; i < k; ++i)
    {
        const J d = J::diff(doc, target);
        h.add(dump_of(d));
        J p = doc;
        p.patch_inplace(d);
        h.add(p == target ? "=" : "!");
        h.add(dump_of(doc.flatten()));
        h.add(dump_of(doc.flatten().unflatten() == doc ? J(1) : J(0)));
        const J bad = parse_j<J>(R"([{"op":"add","path":"/k1/zz","value":1},{"op":"remove","path":"/k0/none/x"}])");
        h.add(guard([&] { J q = doc; q.patch_inplace(bad); return dump_of(q); }));
        acc = J::diff(acc, target).empty() ? acc : acc.patch(J::diff(acc, target));
    }
    h.add(acc == target ? "=" : "!");
    return h.hex();
}

// small public-interface regression gate: documented behaviour of flatten/unflatten/diff/patch
int smoke()
{
#if PROBE_KIND != 1
    return 0;
#else
    bool ok = true;
    const auto check = [&ok](const bool c)
    {
        if (!c)
        {
            ok = false;
        }
    };
    const json j = {{"a", {{"b", 1}, {"c", {1, 2}}}}, {"d", "x"}, {"e", nullptr}};
    check(j.flatten().dump() == R"({"/a/b":1,"/a/c/0":1,"/a/c/1":2,"/d":"x","/e":null})");
    check(j.flatten().unflatten() == j);
    check(json({{"/a/2", 1}}).unflatten().dump() == R"({"a":{"2":1}})");
    check(json({{"/a/0", 1}, {"/a/2", 3}}).unflatten().dump() == R"({"a":[1,null,3]})");
    check(json({{"/~0x/~1y", 1}}).unflatten().dump() == R"({"~x":{"/y":1}})");
    const json source = R"({"baz":"qux","foo":"bar"})"_json;
    const json target = R"({"baz":"boo","hello":["world"]})"_json;
    const json d = json::diff(source, target);
    check(d.dump() == R"([{"op":"replace","path":"/baz","value":"boo"},{"op":"remove","path":"/foo"},{"op":"add","path":"/hello","value":["world"]}])");
    check(source.patch(d) == target);
    check(json::diff(json::parse("[1,2]"), json::parse("[1,2,3]")).dump() == R"([{"op":"add","path":"/-","value":3}])");
    check(json::diff(json::parse(R"({"a/b":1,"c~d":2})"), json::parse(R"({"a/b":2,"c~d":3})"), "/p").dump() == R"([{"op":"replace","path":"/p/a~1b","value":2},{"op":"replace","path":"/p/c~0d","value":3}])");
    const json doc = R"({"a":{"b":[1,2]},"c":"x"})"_json;
    check(doc.patch(R"([{"op":"add","path":"/a/b/1","value":9},{"op":"remove","path":"/c"},{"op":"replace","path":"/a/b/0","value":0},{"op":"test","path":"/a/b/2","value":2}])"_json).dump() == R"({"a":{"b":[0,9,2]}})");
    check(doc.patch(R"([{"op":"move","from":"/a/b","path":"/m"},{"op":"copy","from":"/m/0","path":"/n"},{"op":"add","path":"/m/-","value":3}])"_json).dump() == R"({"a":{},"c":"x","m":[1,2,3],"n":1})");
    const auto code = [&doc](const char* p)
    {
        try
        {
            doc.patch(json::parse(p));
        }
        catch (const json::exception& e)
        {
            return static_cast<int>(e.id);
        }
        return 0;
    };
    check(code(R"([{"op":"remove","path":"/zz"}])") == 403);
    check(code(R"([{"op":"test","path":"/c","value":"y"}])") == 501);
    check(code(R"([{"op":"bogus","path":"/c"}])") == 105);
    check(code(R"({"op":"add"})") == 104);
    std::printf("%s\n", ok ? "SMOKE OK" : "SMOKE FAIL");
    return ok ? 0 : 1;
#endif
}
#endif
} // namespace

int main(int argc, char** argv)
{
    if (argc < 2)
    {
        return 2;
    }
    const std::string mode = argv[1];
#if PROBE_PART == 1
    if (mode == "smoke")
    {
        return smoke();
    }
#endif
    if (argc < 3)
    {
        return 2;
    }
    hasher h;
#if PROBE_PART == 1
    if (mode == "op")
    {
        // op <operation> <shape> <n> <kind> <rate> [skip]
        if (argc < 8)
        {
            return 2;
        }
        const std::string op = argv[2];
        const std::string shape = argv[3];
        const int n = std::atoi(argv[4]);
        const auto rate = static_cast<std::uint32_t>(std::atoi(argv[6]));
        const bool skip = std::string(argv[7]) == "skip";
        const bool reorder = std::string(argv[5]) == "ojson-rev";
        h.add(run_op<PJ>(op, shape, n, rate, reorder, skip));
    }
    else if (mode == "repeat")
    {
        h.add(repeat<PJ>(std::atoi(argv[2])));
    }
#else
    if (mode == "sem")
    {
        run_semantic<PJ>(argv[2], h);
    }
#endif
    std::printf("R %s\n", h.hex().c_str());
    return 0;
}
