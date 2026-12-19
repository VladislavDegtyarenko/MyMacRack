#pragma once
#include <pluginterfaces/vst/ivstmessage.h>
#include <atomic>
#include <map>
#include <string>
#include <variant>
#include <vector>

namespace mymacrack::vst {
using namespace Steinberg;
using namespace Steinberg::Vst;

/** VST components can keep a message or its attributes after notify returns. */
template<class Derived, class Interface, const char *ID>
struct Owned : Interface {
    std::atomic<uint32> references{1};
    uint32 addRef() override { return ++references; }
    uint32 release() override {
        auto remaining = --references;
        if (remaining == 0) {
            delete static_cast<Derived *>(this);
        }
        return remaining;
    }
    tresult queryInterface(const TUID id, void **out) override {
        *out = nullptr;
        if (memcmp(id, ID, 16) && memcmp(id, FUnknown_iid, 16)) {
            return kNoInterface;
        }
        *out = static_cast<Interface *>(this);
        addRef();
        return kResultOk;
    }
};

struct Attributes final : Owned<Attributes, IAttributeList, IAttributeList_iid> {
    using Bytes = std::vector<uint8_t>;
    using String = std::basic_string<Vst::TChar>;
    std::map<std::string, std::variant<int64, double, String, Bytes>> values;

    /** Read a value only when the caller requests the type the sender stored. */
    template<class T>
    const T *find(AttrID key) const {
        auto it = values.find(key);
        return it == values.end() ? nullptr : std::get_if<T>(&it->second);
    }

    tresult setInt(AttrID key, int64 value) override {
        values[key] = value;
        return kResultOk;
    }
    tresult getInt(AttrID key, int64 &out) override {
        auto value = find<int64>(key);
        if (!value) {
            return kResultFalse;
        }
        out = *value;
        return kResultOk;
    }
    tresult setFloat(AttrID key, double value) override {
        values[key] = value;
        return kResultOk;
    }
    tresult getFloat(AttrID key, double &out) override {
        auto value = find<double>(key);
        if (!value) {
            return kResultFalse;
        }
        out = *value;
        return kResultOk;
    }
    tresult setString(AttrID key, const Vst::TChar *text) override {
        values[key] = String(text);
        return kResultOk;
    }
    tresult getString(AttrID key, Vst::TChar *out, uint32 bytes) override {
        auto text = find<String>(key);
        if (!text || bytes < sizeof(*out)) {
            return kResultFalse;
        }
        auto count = text->copy(out, bytes / sizeof(*out) - 1);
        out[count] = 0;
        return kResultOk;
    }
    tresult setBinary(AttrID key, const void *data, uint32 size) override {
        Bytes copy(size);
        if (size) {
            memcpy(copy.data(), data, size);
        }
        values[key] = std::move(copy);
        return kResultOk;
    }
    tresult getBinary(AttrID key, const void *&data, uint32 &size) override {
        auto bytes = find<Bytes>(key);
        if (!bytes) {
            return kResultFalse;
        }
        data = bytes->data();
        size = uint32(bytes->size());
        return kResultOk;
    }
};

struct Message final : Owned<Message, IMessage, IMessage_iid> {
    std::string name;
    Attributes *attributes = new Attributes;
    ~Message() { attributes->release(); }
    FIDString getMessageID() override { return name.c_str(); }
    void setMessageID(FIDString id) override { name = id ? id : ""; }
    IAttributeList *getAttributes() override { return attributes; }
};
}
