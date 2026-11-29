# Graphics stack: cairo/gdk framebuffer, SPIR-V module evaluation, compositor.
cairo_demo --once
spv_demo --once
vk_demo --once
compositor --self-test
compositor --vulkan --self-test
compositor --animate --self-test
compositor --scale 2 --self-test
