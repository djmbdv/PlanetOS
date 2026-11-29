# Saturn inside the compositor: the compositor allocates the shared block, the
# client attaches it, draws and publishes a frame, and the compositor turns the
# published rectangle into damage (no file transport involved). The 'm' at the
# end maximizes the window, which has to hand the client a new surface: confs>=1
# proves the resize was negotiated instead of clipping the old one.
compositor --ext saturn.elf --keys 'abcd^k' --frames 700
ls /tmp
