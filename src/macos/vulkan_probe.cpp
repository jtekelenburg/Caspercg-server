// SPDX-License-Identifier: GPL-3.0-or-later
#include "port_contract.h"
#include <vulkan/vulkan.h>
#include <algorithm>
#include <cstring>
#include <iostream>
#include <vector>

int main()
{
#if !defined(VK_KHR_dynamic_rendering_local_read)
    std::cout << "SKIP: Vulkan headers lack dynamic rendering local read\n";
    return 77;
#else
    uint32_t loader = VK_API_VERSION_1_0;
    if (vkEnumerateInstanceVersion(&loader) != VK_SUCCESS || loader < VK_API_VERSION_1_3) {
        std::cout << "SKIP: loader lacks Vulkan 1.3\n";
        return 77;
    }
    uint32_t count = 0;
    if (vkEnumerateInstanceExtensionProperties(nullptr, &count, nullptr) != VK_SUCCESS) return 1;
    std::vector<VkExtensionProperties> extensions(count);
    if (vkEnumerateInstanceExtensionProperties(nullptr, &count, extensions.data()) != VK_SUCCESS) return 1;
    std::vector<const char*> enabled;
    VkInstanceCreateFlags flags = 0;
#ifdef VK_KHR_portability_enumeration
    if (std::any_of(extensions.begin(), extensions.end(), [](const auto& ext) {
        return std::strcmp(ext.extensionName, VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME) == 0;
    })) {
        enabled.push_back(VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME);
        flags |= VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
    }
#endif
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    app.pApplicationName = "CasparCG macOS capability probe";
    app.apiVersion = VK_API_VERSION_1_3;
    VkInstanceCreateInfo create{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    create.pApplicationInfo = &app;
    create.flags = flags;
    create.enabledExtensionCount = static_cast<uint32_t>(enabled.size());
    create.ppEnabledExtensionNames = enabled.data();
    VkInstance instance{};
    VkResult result = vkCreateInstance(&create, nullptr, &instance);
    if (result == VK_ERROR_INCOMPATIBLE_DRIVER) {
        std::cout << "SKIP: no compatible Vulkan driver\n";
        return 77;
    }
    if (result != VK_SUCCESS) { std::cerr << "vkCreateInstance=" << result << '\n'; return 1; }
    struct InstanceGuard { VkInstance value; ~InstanceGuard() { vkDestroyInstance(value, nullptr); } } guard{instance};
    count = 0;
    if (vkEnumeratePhysicalDevices(instance, &count, nullptr) != VK_SUCCESS) return 1;
    std::vector<VkPhysicalDevice> devices(count);
    if (count && vkEnumeratePhysicalDevices(instance, &count, devices.data()) != VK_SUCCESS) return 1;
    bool compatible = false;
    for (auto device : devices) {
        VkPhysicalDeviceProperties props{};
        vkGetPhysicalDeviceProperties(device, &props);
        uint32_t n = 0;
        if (vkEnumerateDeviceExtensionProperties(device, nullptr, &n, nullptr) != VK_SUCCESS) return 1;
        std::vector<VkExtensionProperties> device_extensions(n);
        if (vkEnumerateDeviceExtensionProperties(device, nullptr, &n, device_extensions.data()) != VK_SUCCESS) return 1;
        const bool local_ext = std::any_of(device_extensions.begin(), device_extensions.end(), [](const auto& ext) {
            return std::strcmp(ext.extensionName, VK_KHR_DYNAMIC_RENDERING_LOCAL_READ_EXTENSION_NAME) == 0;
        });
        if (props.apiVersion < VK_API_VERSION_1_3) {
            std::cout << props.deviceName << ": API below 1.3\n";
            continue;
        }
        VkPhysicalDeviceDynamicRenderingLocalReadFeaturesKHR local{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DYNAMIC_RENDERING_LOCAL_READ_FEATURES_KHR};
        VkPhysicalDeviceVulkan13Features f13{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES};
        VkPhysicalDeviceVulkan12Features f12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES};
        VkPhysicalDeviceFeatures2 features{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};
        features.pNext = &f12; f12.pNext = &f13; f13.pNext = local_ext ? &local : nullptr;
        vkGetPhysicalDeviceFeatures2(device, &features);
        using caspar::macos::vulkan_requirements;
        vulkan_requirements check{true, bool(f12.descriptorIndexing), bool(f12.descriptorBindingPartiallyBound),
            bool(f12.runtimeDescriptorArray), bool(f12.shaderSampledImageArrayNonUniformIndexing),
            bool(f12.timelineSemaphore), bool(f13.dynamicRendering), bool(f13.synchronization2),
            local_ext, bool(local.dynamicRenderingLocalRead)};
        std::cout << props.deviceName << ": descriptorIndexing=" << check.descriptor_indexing
            << " partiallyBound=" << check.partially_bound << " runtimeArray=" << check.runtime_array
            << " nonuniformSampledImage=" << check.nonuniform_sampled_image << " timeline=" << check.timeline
            << " dynamicRendering=" << check.dynamic_rendering << " synchronization2=" << check.sync2
            << " localReadExtension=" << check.local_read_extension << " localRead=" << check.local_read
            << " upstream_feature_gate=" << check.supported() << '\n';
        compatible |= check.supported();
    }
    if (!compatible) std::cout << "SKIP: no device passed upstream feature gate\n";
    return compatible ? 0 : 77; // Capability query, not a rendered frame.
#endif
}
