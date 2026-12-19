/* boot_memory.S da plataforma peripherals: o carregador comum (src/boot/boot_core.S) com os cabeçalhos que o riscv-tools
 * generate-memory-map escreve a partir do platform.yaml daqui, que ligam os fragmentos das extensões deste núcleo. */

#include "memory_map.h"
#include "boot_config.h"

#include "../../../boot/boot_core.S"
