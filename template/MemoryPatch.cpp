#include "r16menu/Headers/MemoryPatch.hpp"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <libkern/OSCacheControl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {
static void *ResolveImageAddress(const char *fileName, uint64_t offset) {
    if (!fileName || !*fileName) {
        if (_dyld_image_count() == 0) return nullptr;
        const struct mach_header *header = _dyld_get_image_header(0);
        return header ? reinterpret_cast<void *>(reinterpret_cast<uintptr_t>(header) + offset) : nullptr;
    }
    const std::string wanted(fileName);
    for (uint32_t i = 0; i < _dyld_image_count(); ++i) {
        const char *imageName = _dyld_get_image_name(i);
        if (!imageName) continue;
        const std::string full(imageName);
        const size_t slash = full.find_last_of('/');
        const std::string base = slash == std::string::npos ? full : full.substr(slash + 1);
        if (base == wanted || full == wanted) {
            const struct mach_header *header = _dyld_get_image_header(i);
            return header ? reinterpret_cast<void *>(reinterpret_cast<uintptr_t>(header) + offset) : nullptr;
        }
    }
    return nullptr;
}

static bool WriteMemory(void *destination, const void *source, size_t length) {
    if (!destination || !source || length == 0) return false;

    const vm_size_t pageSize = vm_page_size;
    const vm_address_t start =
        reinterpret_cast<vm_address_t>(destination) &
        ~(static_cast<vm_address_t>(pageSize) - 1);
    const vm_address_t end =
        (reinterpret_cast<vm_address_t>(destination) + length + pageSize - 1) &
        ~(static_cast<vm_address_t>(pageSize) - 1);
    const vm_size_t regionLength = static_cast<vm_size_t>(end - start);

    vm_region_basic_info_data_64_t info{};
    mach_msg_type_number_t infoCount = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    mach_vm_address_t regionAddress = static_cast<mach_vm_address_t>(start);
    mach_vm_size_t regionSize = 0;

    kern_return_t kr = mach_vm_region(
        mach_task_self(),
        &regionAddress,
        &regionSize,
        VM_REGION_BASIC_INFO_64,
        reinterpret_cast<vm_region_info_t>(&info),
        &infoCount,
        &object
    );
    if (kr != KERN_SUCCESS) return false;

    const vm_prot_t oldProtection = info.protection;
    kr = mach_vm_protect(mach_task_self(),
                         static_cast<mach_vm_address_t>(start),
                         static_cast<mach_vm_size_t>(regionLength),
                         false,
                         VM_PROT_READ | VM_PROT_WRITE | VM_PROT_EXECUTE);
    if (kr != KERN_SUCCESS) {
        if (object != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object);
        return false;
    }

    std::memcpy(destination, source, length);
    sys_icache_invalidate(destination, length);

    const kern_return_t restoreResult =
        mach_vm_protect(mach_task_self(),
                        static_cast<mach_vm_address_t>(start),
                        static_cast<mach_vm_size_t>(regionLength),
                        false,
                        oldProtection);
    if (object != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object);
    return restoreResult == KERN_SUCCESS;
}
static bool ParseHex(const std::string &input, std::vector<uint8_t> &bytes) {
    std::string digits;
    digits.reserve(input.size());
    for (unsigned char c : input) {
        if (std::isxdigit(c)) digits.push_back(static_cast<char>(c));
        else if (std::isspace(c) || c == ',' || c == '&' || c == '-' || c == ':') continue;
        else if (c == 'x' || c == 'X') continue;
        else return false;
    }
    if (digits.empty() || (digits.size() % 2) != 0) return false;
    bytes.clear();
    bytes.reserve(digits.size() / 2);
    for (size_t i = 0; i < digits.size(); i += 2)
        bytes.push_back(static_cast<uint8_t>(std::strtoul(digits.substr(i, 2).c_str(), nullptr, 16)));
    return !bytes.empty();
}
}

MemoryPatch::MemoryPatch() : _address(nullptr), _size(0) {}

MemoryPatch::MemoryPatch(uint64_t absolute_address, const void *patch_code, size_t patch_size)
    : _address(reinterpret_cast<void *>(static_cast<uintptr_t>(absolute_address))), _size(patch_size) {
    if (_address && patch_code && _size) {
        const uint8_t *p = static_cast<const uint8_t *>(patch_code);
        _patch_code.assign(p, p + _size);
    } else { _address = nullptr; _size = 0; }
}

MemoryPatch::MemoryPatch(const char *fileName, uint64_t address, const void *patch_code, size_t patch_size)
    : MemoryPatch(reinterpret_cast<uint64_t>(ResolveImageAddress(fileName, address)), patch_code, patch_size) {}

MemoryPatch::~MemoryPatch() = default;

MemoryPatch MemoryPatch::createWithHex(const char *fileName, uint64_t address, std::string hex) {
    std::vector<uint8_t> bytes;
    if (!ParseHex(hex, bytes)) return MemoryPatch();
    return MemoryPatch(fileName, address, bytes.data(), bytes.size());
}

MemoryPatch MemoryPatch::createWithHex(uint64_t absolute_address, std::string hex) {
    std::vector<uint8_t> bytes;
    if (!ParseHex(hex, bytes)) return MemoryPatch();
    return MemoryPatch(absolute_address, bytes.data(), bytes.size());
}

bool MemoryPatch::isValid() const { return _address && _size && _patch_code.size() == _size; }
size_t MemoryPatch::get_PatchSize() const { return _size; }
void *MemoryPatch::get_TargetAddress() const { return _address; }

bool MemoryPatch::Restore() {
    if (!isValid() || _orig_code.size() != _size) return false;
    return WriteMemory(_address, _orig_code.data(), _size);
}

bool MemoryPatch::Modify() {
    if (!isValid()) return false;
    if (_orig_code.size() != _size) {
        const uint8_t *target = static_cast<const uint8_t *>(_address);
        _orig_code.assign(target, target + _size);
    }
    return WriteMemory(_address, _patch_code.data(), _size);
}

std::string MemoryPatch::get_CurrBytes() {
    if (!isValid()) return {};
    static const char hex[] = "0123456789ABCDEF";
    const uint8_t *bytes = static_cast<const uint8_t *>(_address);
    std::string result;
    result.reserve(_size * 2);
    for (size_t i = 0; i < _size; ++i) {
        result.push_back(hex[(bytes[i] >> 4) & 0xF]);
        result.push_back(hex[bytes[i] & 0xF]);
    }
    return result;
}
