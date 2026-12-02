// SPDX-License-Identifier: MIT
// One-shot Vulkan preflight for the Metal plugin's "no device" path.
//
// What it answers. When the runtime cannot make a Metal device it reports only metal2vulkan's Error::Vulkan(VkResultCode(-3)), i.e. "one
// Vulkan call returned VK_ERROR_INITIALIZATION_FAILED", because the runtime keeps the name of the call in its own log (syslog and the
// Data disk's mesa-*.log), not in the text the plugin forwards to the kernel. This probe repeats the same bring-up by hand on the same
// Turnip dylib the runtime was given, one Vulkan call at a time, and reports every step's VkResult on one line:
//
//   vk1 inst=<r> enum=<r> phys=<n> qfi=<i> qf=<flags> dev=<r> s=<step>
//
//   inst  vkCreateInstance's VkResult                     enum  vkEnumeratePhysicalDevices' VkResult
//   phys  physical devices it returned                    qfi   the queue family the probe used (-1: none)
//   qf    that family's VkQueueFlags (decimal)            dev   vkCreateDevice's VkResult
//   s     the first step that did not succeed, or "ok"    x     a step that was not reached (or a symbol that was not there)
//
// The steps run in that order and stop at the first failure, so "s=dev" next to "dev=-3" means vkCreateDevice itself refused the device
// while instance, enumeration and the queue family were fine -- the runtime's -3 is then that call, not the KMD connection underneath it.
//
// Where the line goes. The plugin sends it through the marker stream it already owns: marker 0x7fff starts a line in the kernel's report2
// row (the one that carries "PUB no device"), 0x70cc streams the characters. This probe uses the sibling start marker 0x7ffe (report), so
// the kernel prints both in the same line: GPU66 PLUGIN report="vk1 ..." report2="PUB no device: ..." -- neither text is lost to the row
// the other one would overwrite.
//
// When it runs. Only from the branch that is already returning nil after device creation failed, and at most once per process (the caller's
// static). Its own objects -- device, instance -- are destroyed before it returns; the Turnip image stays loaded, exactly as the plugin's own
// swaptest path leaves it (dlclose() on an ICD with live thread-locals is not safe here). Nothing after the failure branch reads anything
// this probe touched, so that path returns nil as it did before, and the probe needs no boot argument.
//
// Symbols. libvulkan_freedreno.dylib is a Vulkan *ICD*, so its entry points are reached through vk_icdGetInstanceProcAddr (that is how the
// runtime opens it too: "Turnip is opened as the runtime's Vulkan loader", NativeMetalBridge.rs). Each of the six calls is dlsym()ed by name
// first and falls back to that dispatcher, so the line shows "x" only for a symbol that is genuinely absent.
#ifndef NATIVE_VULKAN_PREFLIGHT_H
#define NATIVE_VULKAN_PREFLIGHT_H
#ifndef VK_NO_PROTOTYPES
#define VK_NO_PROTOTYPES 1
#endif
#include <vulkan/vulkan_core.h>
#include <dlfcn.h>
#include <cstdio>
#include <cstring>

namespace vkpreflight {

// A field the probe never reached (or a symbol that was not in the library): printed as "x", so a reader cannot mistake it for a result.
static const int kNotRun = -0x7fffffff;

// The line the kernel prints. One row is 63 characters (the kernel's report/report2 rows and the plugin's streamText() loop stop there), so
// the fields are appended in order and the tail is dropped rather than the head.
struct Line {
    char text[64] = {};
    size_t length = 0;
    void add(const char *item) {
        const size_t room = sizeof text - 1 - length;
        const size_t size = std::strlen(item);
        const size_t take = size < room ? size : room;
        std::memcpy(text + length, item, take);
        length += take;
        text[length] = 0;
    }
    void field(const char *name, long value, bool reached) {
        char item[40];
        if (reached) std::snprintf(item, sizeof item, " %s=%ld", name, value);
        else std::snprintf(item, sizeof item, " %s=x", name);
        add(item);
    }
    void step(const char *name) {
        char item[24];
        std::snprintf(item, sizeof item, " s=%s", name);
        add(item);
    }
};

// dlsym() the entry point, then ask the ICD's dispatch for it: the same two-step NativeTurnipSmoke.h uses for the loader-less case.
template <typename Function>
static Function entryPoint(void *library, PFN_vkGetInstanceProcAddr dispatch, VkInstance instance, const char *name) {
    if (Function direct = reinterpret_cast<Function>(dlsym(library, name))) return direct;
    if (dispatch) return reinterpret_cast<Function>(dispatch(instance, name));
    return nullptr;
}

template <typename Emit>
static void run(const char *libraryPath, Emit emit) {
    int instanceResult = kNotRun, enumerationResult = kNotRun, deviceResult = kNotRun;
    long devices = 0, family = -1, familyFlags = 0;
    const char *failed = "ok";
    void *library = nullptr;
    PFN_vkGetInstanceProcAddr dispatch = nullptr;
    VkInstance instance = VK_NULL_HANDLE;
    VkPhysicalDevice physical[8] = {};
    uint32_t found = 0;
    bool enumerated = false;

    do {
        if (!libraryPath) {failed = "path"; break;}
        library = dlopen(libraryPath, RTLD_NOW | RTLD_LOCAL);
        if (!library) {failed = "dlopen"; break;}
        // The ICD interface first: this dylib presents itself to a loader, and the runtime opens it the same way.
        dispatch = reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(library, "vk_icdGetInstanceProcAddr"));
        if (!dispatch) dispatch = reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(library, "vkGetInstanceProcAddr"));

        auto createInstance = entryPoint<PFN_vkCreateInstance>(library, dispatch, VK_NULL_HANDLE, "vkCreateInstance");
        if (!createInstance) {failed = "sym"; break;}
        VkApplicationInfo application = {};
        application.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
        application.pApplicationName = "NativeAdrenoMetal preflight";
        application.applicationVersion = 1;
        application.pEngineName = "vkpreflight";
        application.engineVersion = 1;
        application.apiVersion = VK_API_VERSION_1_1;
        VkInstanceCreateInfo create = {};
        create.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
        create.pApplicationInfo = &application;
        instanceResult = createInstance(&create, nullptr, &instance);
        if (instanceResult != VK_SUCCESS || instance == VK_NULL_HANDLE) {failed = "inst"; break;}

        auto enumerateDevices = entryPoint<PFN_vkEnumeratePhysicalDevices>(library, dispatch, instance, "vkEnumeratePhysicalDevices");
        if (!enumerateDevices) {failed = "sym"; break;}
        enumerated = true;
        uint32_t count = 0;
        enumerationResult = enumerateDevices(instance, &count, nullptr);
        if ((enumerationResult == VK_SUCCESS || enumerationResult == VK_INCOMPLETE) && count) {
            if (count > 8) count = 8;
            enumerationResult = enumerateDevices(instance, &count, physical);
            found = count;
            devices = count;
        }
        if (enumerationResult != VK_SUCCESS && enumerationResult != VK_INCOMPLETE) {failed = "enum"; break;}
        if (!found) {failed = "phys"; break;}

        auto familyProperties = entryPoint<PFN_vkGetPhysicalDeviceQueueFamilyProperties>(library, dispatch, instance,
                                                                                       "vkGetPhysicalDeviceQueueFamilyProperties");
        if (!familyProperties) {failed = "sym"; break;}
        uint32_t families = 0;
        familyProperties(physical[0], &families, nullptr);
        if (!families) {failed = "qf"; break;}
        if (families > 16) families = 16;
        VkQueueFamilyProperties properties[16] = {};
        familyProperties(physical[0], &families, properties);
        // The device needs one queue family; the runtime's own bring-up asks for a graphics-capable one when there is one, so the probe does
        // the same and reports the family it used and that family's flags.
        family = 0;
        for (uint32_t i = 0; i < families; ++i)
            if (properties[i].queueFlags & VK_QUEUE_GRAPHICS_BIT) {family = long(i); break;}
        familyFlags = long(properties[unsigned(family)].queueFlags);

        auto createDevice = entryPoint<PFN_vkCreateDevice>(library, dispatch, instance, "vkCreateDevice");
        if (!createDevice) {failed = "sym"; break;}
        float priority = 1.0f;
        VkDeviceQueueCreateInfo queue = {};
        queue.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
        queue.queueFamilyIndex = unsigned(family);
        queue.queueCount = 1;
        queue.pQueuePriorities = &priority;
        VkDeviceCreateInfo deviceCreate = {};
        deviceCreate.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
        deviceCreate.queueCreateInfoCount = 1;
        deviceCreate.pQueueCreateInfos = &queue;
        VkDevice device = VK_NULL_HANDLE;
        deviceResult = createDevice(physical[0], &deviceCreate, nullptr, &device);
        if (deviceResult != VK_SUCCESS) {failed = "dev"; break;}
        if (auto destroyDevice = entryPoint<PFN_vkDestroyDevice>(library, dispatch, instance, "vkDestroyDevice"))
            destroyDevice(device, nullptr);
    } while (false);

    if (instance != VK_NULL_HANDLE) {
        if (auto destroyInstance = entryPoint<PFN_vkDestroyInstance>(library, dispatch, instance, "vkDestroyInstance"))
            destroyInstance(instance, nullptr);
    }

    Line line;
    line.add("vk1");
    line.field("inst", instanceResult, instanceResult != kNotRun);
    line.field("enum", enumerationResult, enumerated);
    line.field("phys", devices, enumerated);
    line.field("qfi", family, family >= 0);
    line.field("qf", familyFlags, family >= 0);
    line.field("dev", deviceResult, deviceResult != kNotRun);
    line.step(failed);
    emit(line.text);
}

}  // namespace vkpreflight

#endif  // NATIVE_VULKAN_PREFLIGHT_H
