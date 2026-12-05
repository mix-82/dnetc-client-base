// CI probe (not for merge): why a Vulkan driver lists no device.
// Prints what Metal says about each GPU, then lists Vulkan devices with a
// debug messenger, so a driver's own error message is shown. Mesa release
// builds give that message only to a messenger.
// Build: cc -o kk_probe kk_probe.m -I<prefix>/include -L<prefix>/lib -lvulkan
//        -framework Metal -framework Foundation
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>
#include <vulkan/vulkan.h>

static VKAPI_ATTR VkBool32 VKAPI_CALL Message(VkDebugUtilsMessageSeverityFlagBitsEXT severity,
    VkDebugUtilsMessageTypeFlagsEXT types, const VkDebugUtilsMessengerCallbackDataEXT *data, void *user)
{
  (void)types;
  (void)user;
  printf("  driver message (severity 0x%x): %s\n", (unsigned)severity, data->pMessage);
  return VK_FALSE;
}

static void PrintMetal(void)
{
  @autoreleasepool
  {
    NSArray<id<MTLDevice>> *devs = MTLCopyAllDevices();
    printf("Metal: %u device(s)\n", (unsigned)[devs count]);
    for (NSUInteger i = 0; i < [devs count]; i++)
    {
      id<MTLDevice> dev = devs[i];
      int metal4 = -1;
      if (@available(macOS 26.0, *))
      {
        metal4 = 0;
        if ([dev supportsFamily:MTLGPUFamilyMetal4])
          metal4 = 1;
      }
      int family = 0;
      while (family < 20 && [dev supportsFamily:(MTLGPUFamily)(MTLGPUFamilyApple1 + family)])
        family++;
      printf("  %u: %s\n", (unsigned)i, [[dev name] UTF8String]);
      printf("     Metal 4 family: %d, highest Apple family: Apple%d\n", metal4, family);
      printf("     recommendedMaxWorkingSetSize: %llu\n", (unsigned long long)[dev recommendedMaxWorkingSetSize]);
      printf("     hasUnifiedMemory: %d, registryID: 0x%llx\n", (int)[dev hasUnifiedMemory],
             (unsigned long long)[dev registryID]);
    }
    [devs release];
  }
}

int main(void)
{
  PrintMetal();

  VkDebugUtilsMessengerCreateInfoEXT msgInfo;
  memset(&msgInfo, 0, sizeof(msgInfo));
  msgInfo.sType           = VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT;
  msgInfo.messageSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_VERBOSE_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_INFO_BIT_EXT |
                            VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT;
  msgInfo.messageType     = VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT | VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT |
                            VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT;
  msgInfo.pfnUserCallback = Message;

  const char *extensions[2];
  uint32_t extensionCount = 0;
  extensions[extensionCount++] = VK_EXT_DEBUG_UTILS_EXTENSION_NAME;

  VkApplicationInfo app;
  memset(&app, 0, sizeof(app));
  app.sType            = VK_STRUCTURE_TYPE_APPLICATION_INFO;
  app.pApplicationName = "kk_probe";
  app.apiVersion       = VK_API_VERSION_1_2;

  VkInstanceCreateInfo instInfo;
  memset(&instInfo, 0, sizeof(instInfo));
  instInfo.sType                   = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
  instInfo.pNext                   = &msgInfo;
  instInfo.pApplicationInfo        = &app;
  instInfo.enabledExtensionCount   = extensionCount;
  instInfo.ppEnabledExtensionNames = extensions;

  printf("Vulkan:\n");
  VkInstance instance = VK_NULL_HANDLE;
  VkResult status = vkCreateInstance(&instInfo, NULL, &instance);
  printf("  vkCreateInstance: %d\n", (int)status);
  if (status != VK_SUCCESS)
    return 1;

  PFN_vkCreateDebugUtilsMessengerEXT createMessenger =
      (PFN_vkCreateDebugUtilsMessengerEXT)vkGetInstanceProcAddr(instance, "vkCreateDebugUtilsMessengerEXT");
  VkDebugUtilsMessengerEXT messenger = VK_NULL_HANDLE;
  if (createMessenger != NULL)
  {
    msgInfo.pNext = NULL;
    status = createMessenger(instance, &msgInfo, NULL, &messenger);
    printf("  vkCreateDebugUtilsMessengerEXT: %d\n", (int)status);
  }
  else
    printf("  vkCreateDebugUtilsMessengerEXT not available\n");

  uint32_t count = 0;
  status = vkEnumeratePhysicalDevices(instance, &count, NULL);
  printf("  vkEnumeratePhysicalDevices: %d, %u device(s)\n", (int)status, count);
  if (status == VK_SUCCESS && count > 0)
  {
    VkPhysicalDevice phys[8];
    if (count > 8)
      count = 8;
    vkEnumeratePhysicalDevices(instance, &count, phys);
    for (uint32_t i = 0; i < count; i++)
    {
      VkPhysicalDeviceProperties props;
      vkGetPhysicalDeviceProperties(phys[i], &props);
      printf("  %u: %s, Vulkan %u.%u.%u\n", i, props.deviceName, VK_VERSION_MAJOR(props.apiVersion),
             VK_VERSION_MINOR(props.apiVersion), VK_VERSION_PATCH(props.apiVersion));
    }
  }
  return 0;
}
