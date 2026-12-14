-- =============================================================================
-- SoC independente de placa: núcleo, caches, interconector, CLINT, PLIC e periféricos
--
-- O SoC liga o núcleo às suas memórias e aos periféricos por contratos de interface e não
-- tem pino de placa, nome de família nem primitiva de fornecedor. Quem o instancia (o topo
-- de simulação ou o topo de uma placa) fornece os relógios, o reset e os backends de memória
-- das regiões que o núcleo alcança pela porta externa, e ele só liga o que recebe.
--
--   | Região        | Face do SoC                                   | Backend que o topo liga                  |
--   | BOOT_MEMORY   | o_if_addr, o_if_rden e i_boot_data            | bloco de memória do FPGA                  |
--   | Instr. direta | o_if_addr e o_imem_addr2 com i_imem_data(2)   | bloco de memória de duas portas           |
--   | Instr. no bus | o_imem_* e i_imem_*                           | chip de FLASH (modelo ou dispositivo)     |
--   | Dados direta  | o_dmem_* e i_dmem_rdata                       | bloco de memória do FPGA                  |
--   | Dados no bus  | o_dmemd_* e o_dmemi_* com i_dmemd_* e i_dmemi_* | chip de RAM (modelo ou dispositivo)     |
--
--   instr_via_port = instr_external (INSTR_ON_BUS do config_pkg)
--   data_via_port = data_external (DATA_ON_BUS do config_pkg)
--
-- Uma cache só existe do lado do protocolo do barramento: a de instruções exige instr_external e a de dados,
-- data_external (a regra do check_isa do config_pkg). O núcleo conhece só a BOOT_MEMORY, a memória de instruções e a
-- de dados, e todo endereço fora delas, ou numa região que está no barramento, sai pela porta externa e chega ao
-- interconector. A face de uma região que não está no barramento fica parada (saídas em zero, entradas ignoradas).
--
--   | Lado das instruções          | Busca de instrução                | Dado das instruções            |
--   | direta                       | memória de instruções do núcleo   | segunda porta da memória       |
--   | no barramento, sem cache     | ponte de busca (ifetch_bridge)    | roteador, árbitro e chip       |
--   | no barramento, com cache     | cache de instruções               | roteador, árbitro e chip       |
--
--   | Lado dos dados               | Acesso a dados                    |
--   | direta                       | memória de dados do núcleo        |
--   | no barramento, sem cache     | interconexão direto ao chip       |
--   | no barramento, com cache     | interconexão, cache e chip        |
--
-- Com as duas memórias no barramento, um roteador por mestre as separa, e a de instruções tem um árbitro entre
-- a busca e os dados. Com só a de instruções no barramento, o roteador dos dados leva o pedido a ela e responde zero
-- fora dela. Com só a de dados no barramento, a cache de dados (ou a interconexão, sem ela) fala direto com o chip.
--
-- Os periféricos (chaves, botões, display, UART, temporizador, CLINT e PLIC) ficam atrás do interconector,
-- nas janelas da tabela de periféricos da plataforma (periph_bases e periph_masks, do pacote
-- de mapa), e o SoC liga cada um pelo índice dele na tabela (os generics *_index). Os papéis de
-- E/S têm a largura por generic (switches_width, keys_width e display_digits), e um papel de largura zero é
-- omitido. A polaridade dos pinos é um generic por papel,
-- resolvido por quem instancia o SoC; o periférico vê sempre o programa ativo em '1'.
--
-- O núcleo e o SoC leem a ISA (base, extensões, interrupções e a cache de dados) do config_pkg gerado do
-- platform.yaml da plataforma, sem genérico de ISA. O SoC confere em asserções que os genéricos do mapa, que
-- quem instancia lê do pacote do mapa, concordam com ele. Todos os tamanhos são genéricos
-- em potência de dois (bytes para
-- a BOOT_MEMORY, bits para as caches), verificados pelo log2_exact.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.interconnect_pkg.all;

entity soc is
    generic (
        -- Tamanho da BOOT_MEMORY em bytes, uma potência de dois de pelo menos 1 KiB.
        boot_memory_size_bytes  : positive;
        -- Fim exclusivo, em KiB, da memória de instruções, que começa logo depois da BOOT_MEMORY.
        rom_end_kib             : natural;
        -- Base, em KiB, da memória de dados.
        data_base_kib           : natural;
        -- Fim exclusivo, em KiB, da memória de dados.
        ram_end_kib             : natural;
        -- A memória de instruções é alcançada pelo barramento, um chip fora do núcleo (INSTR_ON_BUS do pacote de mapa).
        instr_external          : boolean                       := false;
        -- A memória de dados é alcançada pelo barramento, um chip fora do núcleo (DATA_ON_BUS do pacote de mapa).
        data_external           : boolean                       := false;
        -- Número de janelas da tabela de periféricos (PERIPH_COUNT do pacote de mapa).
        periph_count            : natural                       := DEFAULT_PERIPH_COUNT;
        -- Base de cada janela de periférico (PERIPH_BASES do pacote de mapa).
        periph_bases            : addr_array_t                  := default_bases;
        -- Máscara de cada janela de periférico (PERIPH_MASKS do pacote de mapa).
        periph_masks            : addr_array_t                  := default_masks;
        -- O padding de uma janela de periférico termina em erro (STRICT_PERIPH do pacote de mapa).
        strict_periph           : boolean                       := true;
        -- Existe cache de instruções; sem ela, a memória de instruções via porta é lida pela ponte de busca.
        mem_l1i                 : boolean                       := false;
        -- Tamanho da cache de instruções em bits, uma potência de dois (4096 é 4 kbit).
        icache_size_bits        : positive                      := 4096;
        -- Tamanho da cache de dados em bits, uma potência de dois (4096 é 4 kbit).
        dcache_size_bits        : positive                      := 4096;
        -- Palavras da fila de escrita da cache de dados (0 não tem fila); exige a escrita direta, que o SoC sempre usa.
        dcache_write_buffer     : natural                       := 0;
        -- Tamanho em KiB da memória interna da cache de dados, uma potência de dois (0 não tem).
        dcache_scratch_kib      : natural range 0 to 256        := 0;
        -- Base em KiB da memória interna da cache de dados, um múltiplo do tamanho dela.
        dcache_scratch_base_kib : natural                      := 0;
        -- Clocks de um acerto da cache de dados, 1 ou 2: com 1 a cache lê as RAMs um ciclo antes, com o endereço
        -- efetivo que o estágio EX entrega (o_ex_ea do núcleo); 2 é o comportamento sem a leitura adiantada.
        dcache_hit_latency      : natural range 1 to 2          := 2;
        -- Largura da janela de endereços das caches, em bits: a tag guarda os bits abaixo dela (26 é 64 MiB, 27 é 128
        -- MiB); I_CACHE_WINDOW_BITS e D_CACHE_WINDOW_BITS do pacote de mapa têm o mesmo valor.
        cache_window_bits       : natural range 26 to 29        := 26;
        -- Quantidade de contadores de eventos do Zihpm (de 0 a 29), com os índices a partir de 3.
        hpm_counters            : natural range 0 to 29         := 29;
        -- Largura, em bits, de cada contador de eventos do Zihpm.
        hpm_width               : natural range 0 to 64         := 64;
        -- Ciclos de clock do núcleo por incremento do mtime do CLINT.
        clint_tick_cycles       : positive                      := 1;
        -- Índice do CLINT na tabela de periféricos (CLINT_INDEX do pacote de mapa); o padrão é o da tabela padrão de
        -- oito janelas.
        clint_index             : natural                       := 6;
        -- Índice do PLIC, o controlador das interrupções externas, na tabela de periféricos.
        plic_index              : natural                       := 7;
        -- Número de fontes do PLIC; as linhas são as LINE_* abaixo, a partir da 1.
        plic_n_sources          : positive range 6 to 1023      := 6;
        -- Largura da prioridade e do limiar do PLIC, em bits.
        plic_priority_bits      : positive range 1 to 32        := 3;
        -- Largura do endereço de palavra da janela do PLIC (a janela tem 2**(plic_addr_width + 2) bytes).
        plic_addr_width         : positive range 20 to 26       := 20;
        -- As três linhas de interrupção entram no núcleo por um registrador (um ciclo de latência a mais), o que
        -- tira o árbitro do PLIC e o comparador do mtime do caminho que decide a tomada da interrupção.
        registered_irqs         : boolean                       := false;
        -- A cache de instruções escolhe a região pelo endereço registrado, sem a porta de seleção e sem conferir o
        -- endereço a cada consulta: tira a decodificação do PC do caminho até a cache (exige os dois clocks defasados).
        fast_icache_select      : boolean                       := false;
        -- As memórias de instrução (BOOT_MEMORY, memória de instruções interna e a cache de instruções) leem o endereço
        -- do PC do ciclo seguinte (o_if_addr_nx do núcleo) na mesma borda do clock do núcleo, no lugar do PC atual numa
        -- borda adiantada: o laço do PC até a cache deixa de depender da fase do clock de busca, que tem de ter a fase
        -- do núcleo. A instrução do alvo de um desvio, salto ou exceção chega um ciclo depois. Sem cache de instruções
        -- vale para a BOOT_MEMORY e a memória de instruções interna.
        early_fetch_addr        : boolean                       := false;
        -- A última página de 4 KiB da memória de dados (bits ADDR_BITS-1:12 em bypass_page) nunca é guardada na cache
        -- de dados: ali ficam as
        -- palavras que o hospedeiro compartilha com o programa.
        mem_l1d_bypass          : boolean                       := false;
        -- Página de 4 KiB, bits 31:12 do endereço, que a cache de dados não guarda com mem_l1d_bypass.
        bypass_page             : std_logic_vector(ADDR_BITS - 13 downto 0) := (others => '0');
        -- Controlador de FLASH da atualização de programa: comandos do chip (apagar, gravar, proteger) pela janela
        -- flash_ctrl_index, com a interrupção na linha LINE_FLASH e a invalidação das caches pela região gravada.
        soc_flash_ctrl          : boolean                       := false;
        -- Índice do controlador de FLASH na tabela de periféricos.
        flash_ctrl_index        : natural                       := 3;
        -- Índice de cada temporizador de uso geral na tabela de periféricos (TIMER_INDICES do pacote de mapa): uma
        -- instância por elemento, sem teto; o valor padrão (NO_INTEGERS)
        -- não instancia nenhum.
        timer_indices           : integer_vector                := NO_INTEGERS;
        -- Fonte do PLIC de cada temporizador, na mesma ordem (TIMER_IRQ_IDS do pacote de mapa); zero deixa a
        -- interrupção do temporizador sem linha.
        timer_irq_ids           : integer_vector                := NO_INTEGERS;
        -- Índice de cada periférico externo (vídeo, PS/2 e os demais de Peripherals que o topo da placa instancia) na
        -- tabela de periféricos (EXT_INDICES do pacote de mapa): o SoC só leva a janela deles à porta o_ext_*.
        ext_indices             : integer_vector                := NO_INTEGERS;
        -- Fonte do PLIC de cada periférico externo, na mesma ordem (EXT_IRQ_IDS do pacote de mapa); zero deixa a
        -- interrupção sem linha.
        ext_irq_ids             : integer_vector                := NO_INTEGERS;
        -- Largura do endereço de palavra que a porta o_ext_addr leva aos periféricos externos (a maior janela entre
        -- eles).
        ext_addr_width          : positive range 1 to 26        := 16;
        -- Papel das chaves, num bloco GPIO; omitido quando switches_width é zero.
        soc_switches            : boolean                       := false;
        -- Índice das chaves na tabela de periféricos.
        switches_index          : natural                       := 1;
        -- Número de chaves (largura do papel); zero omite o papel.
        switches_width          : natural range 0 to 32         := 10;
        -- Chaves ativas em nível baixo no pino (o programa as vê ativas em '1').
        switches_active_low     : boolean                       := false;
        -- Papel dos botões, num bloco GPIO; omitido quando keys_width é zero.
        soc_keys                : boolean                       := false;
        -- Índice dos botões na tabela de periféricos.
        keys_index              : natural                       := 2;
        -- Número de botões (largura do papel); zero omite o papel.
        keys_width              : natural range 0 to 32         := 4;
        -- Botões ativos em nível baixo no pino (o programa os vê ativos em '1').
        keys_active_low         : boolean                       := false;
        -- Papel do display de sete segmentos; omitido quando display_digits é zero.
        soc_display             : boolean                       := false;
        -- Índice do display na tabela de periféricos.
        display_index           : natural                       := 5;
        -- Número de dígitos do display (largura do papel); zero omite o papel.
        display_digits          : natural range 0 to 8          := 6;
        -- Segmentos acesos em nível baixo no pino.
        display_active_low      : boolean                       := true;
        -- UART cuja outra ponta é o hospedeiro no JTAG.
        soc_uart_jtag           : boolean                       := false;
        -- Índice da UART via JTAG na tabela de periféricos.
        uart_jtag_index         : natural                       := 4;
        -- UART cuja outra ponta são dois pinos (TX e RX) da placa.
        soc_uart_pins           : boolean                       := false;
        -- Índice da UART via pinos na tabela de periféricos.
        uart_pins_index         : natural                       := 3;
        -- Polaridade do pino de transmissão do console em pinos: verdadeiro inverte o nível de o_uart_tx.
        uart_tx_invert          : boolean                       := false;
        -- Polaridade do pino de recepção do console em pinos: verdadeiro inverte o nível de i_uart_rx.
        uart_rx_invert          : boolean                       := false
    );
    port (
        -- Relógio do núcleo e das memórias de dados (estágios ID, EX e MEM).
        i_clk_core          : in    std_logic;
        -- Relógio das memórias de instrução (estágio IF), em fase com o do núcleo.
        i_clk_fetch         : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst               : in    std_logic                     := '0';
        -- Pulso de retirada de instrução do núcleo, que o testbench conta para o CPI.
        o_retire            : out   std_logic;
        -- Endereço de palavra da busca de instrução, para a BOOT_MEMORY e a memória de instruções interna.
        o_if_addr           : out   std_logic_vector(ADDR_BITS - 3 downto 0);
        -- Habilitação de leitura da busca de instrução ('1' = lê).
        o_if_rden           : out   std_logic;
        -- Palavra de instrução lida da BOOT_MEMORY.
        i_boot_data         : in    word_st := (others => '0');
        -- Palavra de instrução lida da memória de instruções interna.
        i_imem_data         : in    word_st := (others => '0');
        -- Endereço de palavra da segunda porta da memória de instruções interna (estágio MEM).
        o_imem_addr2        : out   std_logic_vector(ADDR_BITS - 3 downto 0);
        -- Habilitação de leitura da segunda porta da memória de instruções interna ('1' = lê).
        o_imem_rden2        : out   std_logic;
        -- Palavra de dado lida da segunda porta da memória de instruções interna.
        i_imem_data2        : in    word_st := (others => '0');
        -- Habilita geral da memória de dados interna do núcleo (estágio MEM).
        o_dmem_en           : out   std_logic;
        -- Habilita de escrita da memória de dados interna do núcleo.
        o_dmem_wren         : out   std_logic;
        -- Habilita de leitura da memória de dados interna do núcleo.
        o_dmem_rden         : out   std_logic;
        -- Endereço de byte do acesso à memória de dados interna do núcleo.
        o_dmem_addr         : out   addr_st;
        -- Dado de escrita da memória de dados interna do núcleo.
        o_dmem_wdata        : out   word_st;
        -- Habilita de bytes da escrita na memória de dados interna do núcleo.
        o_dmem_byteena      : out   std_logic_vector(3 downto 0);
        -- Dado lido da memória de dados interna do núcleo.
        i_dmem_rdata        : in    word_st := (others => '0');
        -- Chip de FLASH: endereço de byte do acesso.
        o_imem_addr         : out   addr_st;
        -- Chip de FLASH: habilitação de leitura ('1' = lê).
        o_imem_rden         : out   std_logic;
        -- Chip de FLASH: pedido de linha inteira de cache ('1' = acesso em linha).
        o_imem_line         : out   std_logic;
        -- Chip de FLASH: avanço para a próxima palavra da linha ('1' = avança).
        o_imem_advance      : out   std_logic;
        -- Chip de FLASH: acesso concluído ('1' = pronto).
        i_imem_ready        : in    std_logic                     := '0';
        -- Chip de FLASH: ocupado com um acesso, evento do Zihpm ('1' = ocupado).
        i_imem_busy         : in    std_logic                     := '0';
        -- Chip de FLASH: palavra lida.
        i_imem_rdata        : in    word_st := (others => '0');
        -- Chip de FLASH: linha lida, barramento largo de 96 bits.
        i_imem_rdata_x      : in    std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
        -- Controlador de FLASH: pulso que entrega um comando ao chip.
        o_flash_cmd_valid   : out   std_logic;
        -- Controlador de FLASH: código do comando (001 habilitar escrita, 010 apagar, 011 gravar, 100 proteger, 101
        -- desproteger).
        o_flash_cmd_op      : out   std_logic_vector(2 downto 0);
        -- Controlador de FLASH: endereço de byte do comando.
        o_flash_cmd_addr    : out   addr_st;
        -- Controlador de FLASH: o chip executa um apagar ou uma gravação ('1' = ocupado).
        i_flash_cmd_busy    : in    std_logic                     := '0';
        -- Controlador de FLASH: o latch de escrita do chip está armado ('1').
        i_flash_cmd_wel     : in    std_logic                     := '0';
        -- Controlador de FLASH: o último apagar ou gravar foi recusado ('1').
        i_flash_cmd_refused : in    std_logic                     := '0';
        -- Controlador de FLASH: índice da palavra do buffer de página lida pela gravação do chip.
        i_flash_buf_idx     : in    std_logic_vector(5 downto 0)  := (others => '0');
        -- Controlador de FLASH: palavra do buffer de página, com leitura registrada.
        o_flash_buf_data    : out   word_st;
        -- Região da FLASH regravada: pulso que derruba as linhas das caches de i_inval_first a i_inval_last (bytes).
        i_inval_valid       : in    std_logic                     := '0';
        -- Região da FLASH regravada: primeiro endereço de byte.
        i_inval_first       : in    addr_st := (others => '0');
        -- Região da FLASH regravada: último endereço de byte.
        i_inval_last        : in    addr_st := (others => '0');
        -- Chip de RAM, porta de dados: endereço de byte do acesso.
        o_dmemd_addr        : out   addr_st;
        -- Chip de RAM, porta de dados: dado de escrita.
        o_dmemd_wdata       : out   word_st;
        -- Chip de RAM, porta de dados: habilitação de bytes da escrita.
        o_dmemd_byteena     : out   std_logic_vector(3 downto 0);
        -- Chip de RAM, porta de dados: habilitação de leitura ('1' = lê).
        o_dmemd_rden        : out   std_logic;
        -- Chip de RAM, porta de dados: habilitação de escrita ('1' = escreve).
        o_dmemd_wren        : out   std_logic;
        -- Chip de RAM, porta de dados: pedido de linha inteira de cache ('1' = acesso em linha).
        o_dmemd_line        : out   std_logic;
        -- Chip de RAM, porta de dados: avanço para a próxima palavra da linha ('1' = avança).
        o_dmemd_advance     : out   std_logic;
        -- Chip de RAM, porta de dados: linha a escrever, barramento largo de 96 bits.
        o_dmemd_wdata_x     : out   std_logic_vector(3 * XLEN - 1 downto 0);
        -- Chip de RAM, porta de dados: acesso concluído ('1' = pronto).
        i_dmemd_ready       : in    std_logic                     := '0';
        -- Chip de RAM, porta de dados: palavra lida.
        i_dmemd_rdata       : in    word_st := (others => '0');
        -- Chip de RAM, porta de dados: linha lida, barramento largo de 96 bits.
        i_dmemd_rdata_x     : in    std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
        -- Chip de RAM, porta de instruções: endereço de byte do acesso.
        o_dmemi_addr        : out   addr_st;
        -- Chip de RAM, porta de instruções: habilitação de leitura ('1' = lê).
        o_dmemi_rden        : out   std_logic;
        -- Chip de RAM, porta de instruções: pedido de linha inteira de cache ('1' = acesso em linha).
        o_dmemi_line        : out   std_logic;
        -- Chip de RAM, porta de instruções: avanço para a próxima palavra da linha ('1' = avança).
        o_dmemi_advance     : out   std_logic;
        -- Chip de RAM, porta de instruções: acesso concluído ('1' = pronto).
        i_dmemi_ready       : in    std_logic                     := '0';
        -- Chip de RAM, porta de instruções: palavra lida.
        i_dmemi_rdata       : in    word_st := (others => '0');
        -- Chip de RAM, porta de instruções: linha lida, barramento largo de 96 bits.
        i_dmemi_rdata_x     : in    std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
        -- Chaves (pinos do GPIO), uma por bit do papel.
        io_switches         : inout std_logic_vector(switches_width - 1 downto 0);
        -- Botões (pinos do GPIO), um por bit do papel.
        io_keys             : inout std_logic_vector(keys_width - 1 downto 0);
        -- Segmentos dos displays, o dígito 0 nos bits 6:0 (polaridade de display_active_low).
        o_display_hex       : out   std_logic_vector(7 * display_digits - 1 downto 0);
        -- Valor do registrador do display, quatro bits por dígito.
        o_display_value     : out   std_logic_vector(4 * display_digits - 1 downto 0);
        -- Virtual JTAG do display (o hospedeiro lê e escreve o registrador): clock da cadeia.
        i_display_tck       : in    std_logic                     := '0';
        -- Virtual JTAG do display: dado vindo do hospedeiro.
        i_display_tdi       : in    std_logic                     := '0';
        -- Virtual JTAG do display: dado para o hospedeiro.
        o_display_tdo       : out   std_logic;
        -- Virtual JTAG do display: registrador de instrução.
        i_display_ir_in     : in    std_logic_vector(1 downto 0)  := "00";
        -- Virtual JTAG do display: estado Capture-DR.
        i_display_state_cdr : in    std_logic                     := '0';
        -- Virtual JTAG do display: estado Shift-DR.
        i_display_state_sdr : in    std_logic                     := '0';
        -- Virtual JTAG do display: estado Update-DR.
        i_display_state_udr : in    std_logic                     := '0';
        -- Virtual JTAG do display: estado Update-IR.
        i_display_state_uir : in    std_logic                     := '0';
        -- Bandeira de falha que o hospedeiro grava no display ('1' = houve falha).
        o_display_fail      : out   std_logic;
        -- Virtual JTAG da UART via JTAG: clock da cadeia.
        i_uart_tck          : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: dado vindo do hospedeiro.
        i_uart_tdi          : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: dado para o hospedeiro.
        o_uart_tdo          : out   std_logic;
        -- Virtual JTAG da UART via JTAG: registrador de instrução.
        i_uart_ir_in        : in    std_logic_vector(1 downto 0)  := "00";
        -- Virtual JTAG da UART via JTAG: estado Capture-DR.
        i_uart_state_cdr    : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Shift-DR.
        i_uart_state_sdr    : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Update-DR.
        i_uart_state_udr    : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Update-IR.
        i_uart_state_uir    : in    std_logic                     := '0';
        -- Linha serial de recepção da UART via pinos.
        i_uart_rx           : in    std_logic                     := '1';
        -- Linha serial de transmissão da UART via pinos.
        o_uart_tx           : out   std_logic;
        -- Periféricos externos: endereço de palavra dentro da janela, o mesmo para todos.
        o_ext_addr          : out   std_logic_vector(ext_addr_width - 1 downto 0);
        -- Periféricos externos: dado de escrita, o mesmo para todos.
        o_ext_wdata         : out   word_st;
        -- Periféricos externos: habilitação de bytes da escrita, a mesma para todos.
        o_ext_byteena       : out   std_logic_vector(3 downto 0);
        -- Periféricos externos: pulso de escrita, um bit por periférico na ordem de ext_indices.
        o_ext_we            : out   std_logic_vector(count_of(ext_indices) - 1 downto 0);
        -- Periféricos externos: pulso de leitura, um bit por periférico na ordem de ext_indices.
        o_ext_re            : out   std_logic_vector(count_of(ext_indices) - 1 downto 0);
        -- Periféricos externos: dado lido, 32 bits por periférico na ordem de ext_indices.
        i_ext_rdata         : in    std_logic_vector(count_of(ext_indices) * XLEN - 1 downto 0) := (others => '0');
        -- Periféricos externos: linha de interrupção, um bit por periférico na ordem de ext_indices.
        i_ext_irq           : in    std_logic_vector(count_of(ext_indices) - 1 downto 0)        := (others => '0')
    );
end entity soc;

architecture behaviour of soc is

    -- Tamanho da BOOT_MEMORY em KiB: onde a memória de instruções começa, o que a cache de instruções usa para
    -- reconhecê-la.
    constant BOOT_KIB : natural := boot_memory_size_bytes / 1024;

    -- Existe cache de dados no núcleo, do config_pkg; sem ela, a memória de dados via porta é acessada direto, palavra
    -- a palavra.
    constant MEM_L1D : boolean := work.config_pkg.MEM_L1D;
    -- Interrupções de máquina, do config_pkg: o CLINT e o controlador externo ficam na janela de periféricos e as
    -- três linhas chegam ao núcleo, que só as habilita com Zicsr.
    constant PRIV_M_INTERRUPTS : boolean := work.config_pkg.PRIV_M_INTERRUPTS;

    -- A memória de instruções é alcançada pela porta do núcleo, pelo barramento: está fora do chip, com ou sem cache de
    -- instruções.
    constant INSTR_PORT : boolean := instr_external;
    -- A memória de dados é alcançada pela porta do núcleo, pelo barramento: está fora do chip, com ou sem cache de
    -- dados.
    constant DATA_PORT : boolean := data_external;

    -- O papel de E/S existe: pedido pelo generic e com largura maior que zero.
    constant HAS_SWITCHES_ROLE : boolean := soc_switches and switches_width > 0;
    -- O papel dos botões existe: pedido pelo generic e com largura maior que zero.
    constant HAS_KEYS_ROLE     : boolean := soc_keys and keys_width > 0;
    -- O papel do display existe: pedido pelo generic e com pelo menos um dígito.
    constant HAS_DISPLAY_ROLE  : boolean := soc_display and display_digits > 0;

    -- Número de temporizadores de uso geral: os elementos de timer_indices, ou zero com o valor padrão NO_INTEGERS.
    constant TIMER_N : natural := count_of(timer_indices);
    -- Número de fontes do PLIC dos temporizadores: os elementos de timer_irq_ids, ou zero com o valor padrão.
    constant TIMER_IRQ_N : natural := count_of(timer_irq_ids);

    -- Há algum periférico na janela de periféricos: o CLINT e o PLIC, ou os do topo da placa.
    constant SOC_PERIPHERALS : boolean :=
        PRIV_M_INTERRUPTS or HAS_SWITCHES_ROLE or HAS_KEYS_ROLE or HAS_DISPLAY_ROLE or soc_uart_jtag or soc_uart_pins
        or TIMER_N > 0 or count_of(ext_indices) > 0;

    -- Linhas do PLIC: o identificador da fonte de cada periférico, o mesmo em toda plataforma (as listas
    -- `interrupts.sources` dos platform.yaml repetem estes números, e `make check-irq-sources` os confere).
    -- UART serial pelos pinos.
    constant LINE_UART      : positive := 1;
    -- UART sobre JTAG.
    constant LINE_UART_JTAG : positive := 2;
    -- Chaves SW (GPIO).
    constant LINE_SWITCHES  : positive := 3;
    -- Botões KEY (GPIO).
    constant LINE_KEYS      : positive := 4;
    -- Os temporizadores de uso geral não têm linha fixa: cada um usa a sua de timer_irq_ids (a 5 é a primeira livre).
    -- Controlador de FLASH (só a plataforma de0-cv tem o chip).
    constant LINE_FLASH     : positive := 6;

    -- Pinos do papel GPIO como um único grupo: o campo de 8 bits do grupo vale o número de pinos.
    function gpio_group_sizes (pins : positive) return std_logic_vector is
    begin

        return std_logic_vector(to_unsigned(pins, 8));

    end function gpio_group_sizes;

    -- Lista dos pinos do grupo na ordem natural, um campo de 8 bits por pino (o pino k vale k).
    function gpio_group_members (pins : positive) return std_logic_vector is

        -- Lista dos pinos montada campo a campo, um byte por pino.
        variable result : std_logic_vector(8 * pins - 1 downto 0);

    begin

        for k in 0 to pins - 1 loop

            result(8 * k + 7 downto 8 * k) := std_logic_vector(to_unsigned(k, 8));

        end loop;

        return result;

    end function gpio_group_members;

    -- Polaridade de todos os pinos do papel: '1' em cada bit quando o papel é ativo em nível baixo.
    function gpio_pin_lows (pins : positive; low : boolean) return std_logic_vector is

        -- Polaridade de cada pino, um bit por pino.
        variable result : std_logic_vector(pins - 1 downto 0) := (others => '0');

    begin

        if low then
            result := (others => '1');
        end if;

        return result;

    end function gpio_pin_lows;

    -- Início, em KiB, da seleção pelo endereço registrado da cache de instruções; -1 usa a porta de seleção.

    function ic_select_from (fast : boolean; start_kib : natural) return integer is
    begin

        if fast then
            return start_kib;
        end if;

        return -1;

    end function ic_select_from;

    -- Base, em KiB, do alias das instruções que a cache de dados entrega ao roteador (0x20000000, bits 31:26 em
    -- "001000").
    constant INSTR_ALIAS_BASE_KIB : natural := 2 ** 19;
    -- Fim exclusivo, em KiB, do alias das instruções (0x40000000), o dobro da base.
    constant INSTR_ALIAS_END_KIB  : natural := 2 * INSTR_ALIAS_BASE_KIB;

    -- Base da região de instruções, em KiB, nos endereços que o roteador dos dados vê: a cache de dados os
    -- troca pelos do alias das instruções, e sem ela chegam os do mapa.
    constant D_INSTR_BASE_KIB : natural := pick(MEM_L1D, INSTR_ALIAS_BASE_KIB, BOOT_KIB);
    -- Fim exclusivo da região de instruções, em KiB, nos endereços que o roteador dos dados vê.
    constant D_INSTR_END_KIB  : natural := pick(MEM_L1D, INSTR_ALIAS_END_KIB, rom_end_kib);

    -- Primeiro KiB da memória de instruções, do config_pkg: ela pode começar bem acima da BOOT_MEMORY.
    constant INSTR_FIRST_KIB : natural := to_integer(shift_right(work.config_pkg.INSTR_BASE, 10));
    -- Fim da memória de instruções dentro do alias, em KiB: rom_end_kib, limitado ao tamanho do alias para a soma com a
    -- base dele caber nos 32 bits de endereço com as instruções num endereço alto.
    constant ALIAS_SPAN_KIB : natural := pick(rom_end_kib < INSTR_ALIAS_BASE_KIB, rom_end_kib, INSTR_ALIAS_BASE_KIB);

    -- Janela, em KiB, que o chip da FLASH atende a partir da base que o roteador dos dados vê: da base da região até o
    -- fim da memória de instruções. Com a cache de dados o endereço chega no alias e conserva os bits baixos, então a
    -- janela conta desde o começo do alias; sem ela conta desde a BOOT_MEMORY.
    constant D_INSTR_WINDOW_KIB : natural := pick(MEM_L1D, ALIAS_SPAN_KIB, rom_end_kib - BOOT_KIB);
    -- Janela, em KiB, que o chip da FLASH atende a partir da base do alias da
    -- cache de instruções.
    constant I_INSTR_WINDOW_KIB : natural := ALIAS_SPAN_KIB;

    -- Periféricos de instância única que o SoC liga, na ordem em que as asserções os conferem: CLINT, PLIC, chaves,
    -- botões, display, UART via JTAG, UART via pinos e controlador de FLASH.
    constant PRESENT : boolean_vector(0 to 7) :=
        (PRIV_M_INTERRUPTS, PRIV_M_INTERRUPTS, HAS_SWITCHES_ROLE, HAS_KEYS_ROLE, HAS_DISPLAY_ROLE,
         soc_uart_jtag, soc_uart_pins, soc_flash_ctrl);
    -- Índice de cada um desses periféricos na tabela de janelas.
    constant INDICES : integer_vector(0 to 7) :=
        (clint_index, plic_index, switches_index, keys_index, display_index, uart_jtag_index,
         uart_pins_index, flash_ctrl_index);

    -- Os periféricos presentes têm índice dentro da tabela e dois deles não dividem o mesmo índice.
    function indices_valid return boolean is
    begin

        for i in PRESENT'range loop

            if PRESENT(i) and INDICES(i) >= periph_count then
                return false;
            end if;

            for j in 0 to i - 1 loop

                if PRESENT(i) and PRESENT(j) and INDICES(i) = INDICES(j) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function indices_valid;

    -- Cada temporizador tem índice dentro da tabela, que não é o de outro periférico nem o de outro temporizador.
    function timer_indices_valid return boolean is
    begin

        for t in timer_indices'low to timer_indices'low + TIMER_N - 1 loop

            if timer_indices(t) < 0 or timer_indices(t) >= periph_count then
                return false;
            end if;

            for i in PRESENT'range loop

                if PRESENT(i) and INDICES(i) = timer_indices(t) then
                    return false;
                end if;

            end loop;

            for u in timer_indices'low to t - 1 loop

                if timer_indices(u) = timer_indices(t) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function timer_indices_valid;

    -- As linhas do PLIC dos temporizadores: cada uma cabe no PLIC, não é linha fixa de outro periférico e não repete
    -- (zero deixa o temporizador sem linha).
    function timer_lines_valid return boolean is
    begin

        for t in timer_irq_ids'low to timer_irq_ids'low + TIMER_IRQ_N - 1 loop

            if timer_irq_ids(t) < 0 or timer_irq_ids(t) > plic_n_sources then
                return false;
            end if;

            if timer_irq_ids(t) /= 0
               and (timer_irq_ids(t) = LINE_UART or timer_irq_ids(t) = LINE_UART_JTAG
                    or timer_irq_ids(t) = LINE_SWITCHES or timer_irq_ids(t) = LINE_KEYS
                    or timer_irq_ids(t) = LINE_FLASH) then
                return false;
            end if;

            for u in timer_irq_ids'low to t - 1 loop

                if timer_irq_ids(t) /= 0 and timer_irq_ids(u) = timer_irq_ids(t) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function timer_lines_valid;

    -- Pinos de um bloco GPIO de um só grupo, na ordem 0 a count - 1: o campo de 8 bits do membro k guarda o pino k.
    function identity_members (count : positive) return std_logic_vector is
        -- Um campo de 8 bits por pino, com o índice do pino.
        variable members : std_logic_vector(8 * count - 1 downto 0);
    begin

        for k in 0 to count - 1 loop

            members(8 * k + 7 downto 8 * k) := std_logic_vector(to_unsigned(k, 8));

        end loop;

        return members;

    end function identity_members;

    -- Direção fixa de cada pino de um papel de entrada (chaves e botões): "01" é só entrada.
    function input_pin_dirs (count : positive) return std_logic_vector is
        -- Dois bits por pino, com a direção fixa.
        variable dirs : std_logic_vector(2 * count - 1 downto 0);
    begin

        for k in 0 to count - 1 loop

            dirs(2 * k + 1 downto 2 * k) := "01";

        end loop;

        return dirs;

    end function input_pin_dirs;

    -- Polaridade de cada pino de um papel: '1' é ativo em nível baixo.
    function active_low_pins (count : positive; low : boolean) return std_logic_vector is
        -- Um bit de polaridade por pino.
        variable polarity : std_logic_vector(count - 1 downto 0);
    begin

        for k in 0 to count - 1 loop

            if low then
                polarity(k) := '1';
            else
                polarity(k) := '0';
            end if;

        end loop;

        return polarity;

    end function active_low_pins;

    -- Cada periférico externo tem índice dentro da tabela, que não é o de outro periférico, o de um temporizador nem o
    -- de outro periférico externo.
    function ext_indices_valid return boolean is
    begin

        for e in ext_indices'low to ext_indices'low + count_of(ext_indices) - 1 loop

            if ext_indices(e) < 0 or ext_indices(e) >= periph_count then
                return false;
            end if;

            for i in PRESENT'range loop

                if PRESENT(i) and INDICES(i) = ext_indices(e) then
                    return false;
                end if;

            end loop;

            for t in timer_indices'range loop

                if timer_indices(t) = ext_indices(e) then
                    return false;
                end if;

            end loop;

            for u in ext_indices'low to e - 1 loop

                if ext_indices(u) = ext_indices(e) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function ext_indices_valid;

    -- As linhas do PLIC dos periféricos externos: cada uma cabe no PLIC, não é linha fixa de outro periférico, não é a
    -- de um temporizador e não repete (zero deixa o periférico sem linha).
    function ext_lines_valid return boolean is
    begin

        for e in ext_irq_ids'low to ext_irq_ids'low + count_of(ext_irq_ids) - 1 loop

            if ext_irq_ids(e) < 0 or ext_irq_ids(e) > plic_n_sources then
                return false;
            end if;

            if ext_irq_ids(e) /= 0
               and (ext_irq_ids(e) = LINE_UART or ext_irq_ids(e) = LINE_UART_JTAG
                    or ext_irq_ids(e) = LINE_SWITCHES or ext_irq_ids(e) = LINE_KEYS
                    or ext_irq_ids(e) = LINE_FLASH) then
                return false;
            end if;

            for t in timer_irq_ids'range loop

                if ext_irq_ids(e) /= 0 and timer_irq_ids(t) = ext_irq_ids(e) then
                    return false;
                end if;

            end loop;

            for u in ext_irq_ids'low to e - 1 loop

                if ext_irq_ids(e) /= 0 and ext_irq_ids(u) = ext_irq_ids(e) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function ext_lines_valid;

    -- Primeiro endereço da memória de instruções, do config_pkg.
    constant INSTR_FIRST : addr_st := std_logic_vector(work.config_pkg.INSTR_BASE(ADDR_BITS - 1 downto 0));
    -- Último endereço da memória de instruções, do config_pkg.
    constant INSTR_LAST  : addr_st := std_logic_vector(resize(work.config_pkg.INSTR_END - 1, ADDR_BITS));
    -- Primeiro endereço da memória de dados, do config_pkg.
    constant DATA_FIRST   : addr_st := std_logic_vector(work.config_pkg.DATA_BASE(ADDR_BITS - 1 downto 0));
    -- Último endereço da memória de dados, do config_pkg.
    constant DATA_LAST    : addr_st := std_logic_vector(resize(work.config_pkg.DATA_END - 1, ADDR_BITS));

    -- Tamanho máximo, em KiB, de uma região que a janela das caches cobre.
    constant CACHE_WINDOW_KIB : natural := 2 ** (cache_window_bits - 10);

    -- Sinais do núcleo: busca de instrução e memória de instruções interna.
    signal if_addr     : addr_st;
    -- Endereço de busca do PC do ciclo seguinte (o_if_addr_nx do núcleo).
    signal if_addr_nx  : addr_st;
    -- Endereço que as memórias de instrução leem: o do ciclo seguinte com early_fetch_addr, ou o PC atual.
    signal if_addr_mem : addr_st;
    -- Habilitação de leitura da busca de instrução ('1' = lê).
    signal if_rden     : std_logic;
    -- Endereço da segunda porta das instruções (estágio MEM).
    signal imem_addr2 : addr_st;
    -- Habilitação de leitura da segunda porta das instruções ('1' = lê).
    signal imem_rden2 : std_logic;

    -- Sinais do núcleo: RAM interna.
    signal dmem_addr    : addr_st;
    -- Dado de escrita na memória de dados do núcleo.
    signal dmem_wdata   : word_st;
    -- Habilitação geral da memória de dados do núcleo (estágio MEM).
    signal dmem_en      : std_logic;
    -- Habilitação de escrita da memória de dados do núcleo ('1' = escreve).
    signal dmem_wren    : std_logic;
    -- Habilitação de leitura da memória de dados do núcleo ('1' = lê).
    signal dmem_rden    : std_logic;
    -- Habilitação de bytes da escrita na memória de dados do núcleo.
    signal dmem_byteena : std_logic_vector(3 downto 0);

    -- Interrupções de máquina do núcleo: timer (MTIP) e software (MSIP) do CLINT, externa (MEIP) do controlador.
    signal irq_timer      : std_logic                                 := '0';
    -- Endereço de dado em uma página que a cache de dados não guarda (mem_l1d_bypass).
    signal dc_bypass      : std_logic                                 := '0';
    -- mtime do CLINT, que o CSR time do núcleo espelha (zero sem CLINT).
    signal clint_mtime    : std_logic_vector(63 downto 0)             := (others => '0');
    -- Interrupção de software de máquina (MSIP), saída do CLINT.
    signal irq_software   : std_logic                                 := '0';
    -- As três linhas de interrupção como o núcleo as recebe (direto, ou por um registrador com registered_irqs).
    signal irq_timer_q    : std_logic                                 := '0';
    -- Interrupção de software de máquina (MSIP) como o núcleo a recebe.
    signal irq_software_q : std_logic                                 := '0';
    -- Interrupção externa de máquina (MEIP) como o núcleo a recebe.
    signal irq_external_q : std_logic                                 := '0';
    -- Interrupção externa de máquina (MEIP), saída do PLIC.
    signal irq_external   : std_logic                                 := '0';
    -- Linhas de interrupção dos periféricos para o PLIC; uma ausente fica em zero.
    signal irq_lines      : std_logic_vector(plic_n_sources downto 1) := (others => '0');
    -- Interrupção de overflow de cada temporizador, na ordem de timer_indices.
    signal timer_irq      : std_logic_vector(timer_indices'low to timer_indices'low + last_index(TIMER_N)) :=
        (others => '0');

    -- Janela de periféricos: deslocamento de palavra dentro do periférico (a janela do PLIC é a maior).
    signal p_addr    : std_logic_vector(plic_addr_width - 1 downto 0);
    -- Janela de periféricos: dado de escrita.
    signal p_wdata   : word_st;
    -- Janela de periféricos: habilita de bytes da escrita.
    signal p_byteena : std_logic_vector(3 downto 0);
    -- Janela de periféricos: pulso de escrita, um bit por periférico.
    signal p_we      : std_logic_vector(periph_count - 1 downto 0);
    -- Janela de periféricos: pulso de leitura, um bit por periférico.
    signal p_re      : std_logic_vector(periph_count - 1 downto 0);
    -- Janela de periféricos: dados lidos, 32 bits por periférico.
    signal p_rdata   : std_logic_vector(periph_count * XLEN - 1 downto 0) := (others => '0');

    -- Sinais do núcleo: barramento externo de dados.
    signal sdram_addr    : addr_st;
    -- Dado de escrita do barramento externo do núcleo.
    signal sdram_wdata   : word_st;
    -- Habilitação de bytes da escrita no barramento externo.
    signal sdram_byteena : std_logic_vector(3 downto 0);
    -- Habilitação de leitura do barramento externo ('1' = lê).
    signal sdram_rden    : std_logic;
    -- Habilitação de escrita do barramento externo ('1' = escreve).
    signal sdram_wren    : std_logic;
    -- O acesso externo do núcleo cai numa memória do barramento (a de instruções ou a de dados), classificado e
    -- registrado pelo núcleo.
    signal sdram_is_mem  : std_logic;
    -- Endereço efetivo do acesso que está em EX, que a cache de dados lê um ciclo antes do acesso (dcache_hit_latency =
    -- 1).
    signal ex_ea_nx      : addr_st;
    -- Dado lido do barramento externo devolvido ao núcleo.
    signal sdram_rdata   : word_st := (others => '0');
    -- Resposta do barramento externo pronta ('1' = pronta).
    signal sdram_ready   : std_logic                     := '1';
    -- Avanço do pipeline do núcleo liberado pela memória ('1' = avança).
    signal mem_advance   : std_logic;

    -- Sinais do núcleo: cache de instruções.
    signal ic_data  : word_st := (others => '0');
    -- Cache de instruções pronta com a palavra pedida ('1' = pronta).
    signal ic_ready : std_logic                     := '1';
    -- Seleciona a cache de instruções para a região de instruções ('1' = selecionada).
    signal ic_sel   : std_logic;
    -- Invalidação da cache de instruções pelo FENCE.I ('1' = invalida).
    signal ic_inval : std_logic;
    -- Pedido de flush da cache de dados que o FENCE.I do núcleo faz antes de invalidar a cache de instruções.
    signal dc_flush : std_logic;

    -- Pulso de retirada de instrução do núcleo, que o testbench conta para o CPI.
    signal core_retire : std_logic;
    -- O acesso externo do núcleo terminou sem escravo que o atenda: falha de acesso, junto com o ready.
    signal ext_error   : std_logic;

    -- Eventos das caches e do chip de FLASH para o Zihpm.
    signal ic_miss        : std_logic := '0';
    -- Pulso de falha (miss) na cache de dados, evento do Zihpm.
    signal dc_miss        : std_logic := '0';
    -- Chip de FLASH ocupado com um acesso, evento do Zihpm ('1' = ocupado).
    signal flash_busy     : std_logic;
    -- Eventos externos do Zihpm: bit 0 falha de instrução, bit 1 falha de dados, bit 2 chip de FLASH ocupado.
    signal hpm_ext_events : std_logic_vector(2 downto 0);

    -- Interconexão e cache de dados: lado do núcleo e lado da memória.
    signal m_addr    : addr_st;
    -- Interconexão do núcleo para a cache de dados: dado de escrita.
    signal m_wdata   : word_st;
    -- Interconexão do núcleo para a cache de dados: habilitação de bytes da escrita.
    signal m_byteena : std_logic_vector(3 downto 0);
    -- Interconexão do núcleo para a cache de dados: habilitação de leitura ('1' = lê).
    signal m_rden    : std_logic;
    -- Interconexão do núcleo para a cache de dados: habilitação de escrita ('1' = escreve).
    signal m_wren    : std_logic;
    -- Interconexão do núcleo para a cache de dados: acesso concluído ('1' = pronto).
    signal m_ready   : std_logic;
    -- Interconexão do núcleo para a cache de dados: dado lido.
    signal m_rdata   : word_st;
    -- Cache de dados, lado da memória: endereço de byte do acesso.
    signal dd_addr   : addr_st;
    -- Cache de dados, lado da memória: dado de escrita.
    signal dd_wdata  : word_st;
    -- Cache de dados, lado da memória: habilitação de bytes da escrita.
    signal dd_be     : std_logic_vector(3 downto 0);
    -- Cache de dados, lado da memória: habilitação de leitura ('1' = lê).
    signal dd_rden   : std_logic;
    -- Cache de dados, lado da memória: habilitação de escrita ('1' = escreve).
    signal dd_wren   : std_logic;
    -- Cache de dados, lado da memória: pedido de linha inteira de cache ('1' = acesso em linha).
    signal dd_line   : std_logic;
    -- Cache de dados, lado da memória: avanço para a próxima palavra da linha ('1' = avança).
    signal dd_adv    : std_logic;
    -- Cache de dados, lado da memória: acesso concluído ('1' = pronto).
    signal dd_ready  : std_logic;
    -- Cache de dados, lado da memória: dado lido.
    signal dd_rdata  : word_st;
    -- Cache de dados, lado da memória: linha a escrever, barramento largo de 96 bits.
    signal dd_wdx    : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Cache de dados, lado da memória: linha lida, barramento largo de 96 bits.
    signal dd_rdx    : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Cache de dados concluiu o acesso pendente ('1' = concluído).
    signal dc_done   : std_logic;
    -- Cache de dados ocupada com um acesso ao chip ('1' = ocupada).
    signal dc_busy   : std_logic;

    -- Cache de instruções: lado da memória.
    signal id_addr  : addr_st;
    -- Cache de instruções, lado da memória: habilitação de leitura ('1' = lê).
    signal id_rden  : std_logic;
    -- Cache de instruções, lado da memória: avanço para a próxima palavra da linha ('1' = avança).
    signal id_adv   : std_logic;
    -- Cache de instruções, lado da memória: acesso concluído ('1' = pronto).
    signal id_ready : std_logic;
    -- Cache de instruções, lado da memória: dado lido.
    signal id_rdata : word_st;
    -- Cache de instruções, lado da memória: pedido de linha inteira de cache ('1' = acesso em linha).
    signal id_line  : std_logic;
    -- Cache de instruções, lado da memória: linha lida, barramento largo de 96 bits.
    signal id_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);

    -- Roteadores por região (as duas memórias externas): lado do chip de RAM de cada um.
    signal si_addr  : addr_st;
    -- Roteador da busca para o chip de RAM: dado de escrita.
    signal si_wdata : word_st;
    -- Roteador da busca para o chip de RAM: habilitação de bytes da escrita.
    signal si_be    : std_logic_vector(3 downto 0);
    -- Roteador da busca para o chip de RAM: habilitação de leitura ('1' = lê).
    signal si_rden  : std_logic;
    -- Roteador da busca para o chip de RAM: habilitação de escrita ('1' = escreve).
    signal si_wren  : std_logic;
    -- Roteador da busca para o chip de RAM: pedido de linha inteira de cache ('1' = acesso em linha).
    signal si_line  : std_logic;
    -- Roteador da busca para o chip de RAM: avanço para a próxima palavra da linha ('1' = avança).
    signal si_adv   : std_logic;
    -- Roteador da busca para o chip de RAM: acesso concluído ('1' = pronto).
    signal si_ready : std_logic;
    -- Roteador da busca para o chip de RAM: dado lido.
    signal si_rdata : word_st;
    -- Roteador da busca para o chip de RAM: linha a escrever, barramento largo de 96 bits.
    signal si_wdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Roteador da busca para o chip de RAM: linha lida, barramento largo de 96 bits.
    signal si_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Roteador de dados para o chip de RAM: endereço de byte do acesso.
    signal sd_addr  : addr_st;
    -- Roteador de dados para o chip de RAM: dado de escrita.
    signal sd_wdata : word_st;
    -- Roteador de dados para o chip de RAM: habilitação de bytes da escrita.
    signal sd_be    : std_logic_vector(3 downto 0);
    -- Roteador de dados para o chip de RAM: habilitação de leitura ('1' = lê).
    signal sd_rden  : std_logic;
    -- Roteador de dados para o chip de RAM: habilitação de escrita ('1' = escreve).
    signal sd_wren  : std_logic;
    -- Roteador de dados para o chip de RAM: pedido de linha inteira de cache ('1' = acesso em linha).
    signal sd_line  : std_logic;
    -- Roteador de dados para o chip de RAM: avanço para a próxima palavra da linha ('1' = avança).
    signal sd_adv   : std_logic;
    -- Roteador de dados para o chip de RAM: acesso concluído ('1' = pronto).
    signal sd_ready : std_logic;
    -- Roteador de dados para o chip de RAM: dado lido.
    signal sd_rdata : word_st;
    -- Roteador de dados para o chip de RAM: linha a escrever, barramento largo de 96 bits.
    signal sd_wdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Roteador de dados para o chip de RAM: linha lida, barramento largo de 96 bits.
    signal sd_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);

    -- Roteadores por região (as duas memórias externas): lado do chip de FLASH.
    -- Endereço e dado lido dos roteadores A, B e C do chip de FLASH.
    signal fa_addr  : addr_st;
    -- Roteador A, lado da FLASH: dado lido.
    signal fa_rdata : word_st;
    -- Roteador B, lado da FLASH: endereço.
    signal fb_addr  : addr_st;
    -- Roteador B, lado da FLASH: dado lido.
    signal fb_rdata : word_st;
    -- Roteador C, lado da FLASH: endereço.
    signal fc_addr  : addr_st;
    -- Roteador C, lado da FLASH: dado lido.
    signal fc_rdata : word_st;
    -- Roteador A para o chip de FLASH: leitura, pedido de linha, avanço e resposta pronta.
    signal fa_rden  : std_logic;
    -- Roteador A, lado da FLASH: pedido de linha de cache.
    signal fa_line  : std_logic;
    -- Roteador A, lado da FLASH: avanço para a próxima palavra da linha.
    signal fa_adv   : std_logic;
    -- Roteador A, lado da FLASH: acesso concluído.
    signal fa_ready : std_logic;
    -- Roteador B para o chip de FLASH: leitura, pedido de linha, avanço e resposta pronta.
    signal fb_rden  : std_logic;
    -- Roteador B, lado da FLASH: pedido de linha de cache.
    signal fb_line  : std_logic;
    -- Roteador B, lado da FLASH: avanço para a próxima palavra da linha.
    signal fb_adv   : std_logic;
    -- Roteador B, lado da FLASH: acesso concluído.
    signal fb_ready : std_logic;
    -- Roteador C para o chip de FLASH: leitura, pedido de linha, avanço e resposta pronta.
    signal fc_rden  : std_logic;
    -- Roteador C, lado da FLASH: pedido de linha de cache.
    signal fc_line  : std_logic;
    -- Roteador C, lado da FLASH: avanço para a próxima palavra da linha.
    signal fc_adv   : std_logic;
    -- Roteador C, lado da FLASH: acesso concluído.
    signal fc_ready : std_logic;
    -- Linhas lidas dos roteadores A, B e C, barramentos largos de 96 bits.
    signal fa_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Roteador B, lado da FLASH: linha larga lida de 96 bits.
    signal fb_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Roteador C, lado da FLASH: linha larga lida de 96 bits.
    signal fc_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);

    -- Portas do chip de RAM externo: dados e instruções.
    signal rc_d_addr  : addr_st := (others => '0');
    -- Porta de dados do chip de RAM externo: dado de escrita.
    signal rc_d_wdata : word_st := (others => '0');
    -- Porta de dados do chip de RAM externo: habilitação de bytes da escrita.
    signal rc_d_be    : std_logic_vector(3 downto 0)  := (others => '0');
    -- Porta de dados do chip de RAM externo: habilitação de leitura ('1' = lê).
    signal rc_d_rden  : std_logic                     := '0';
    -- Porta de dados do chip de RAM externo: habilitação de escrita ('1' = escreve).
    signal rc_d_wren  : std_logic                     := '0';
    -- Porta de dados do chip de RAM externo: pedido de linha inteira de cache ('1' = acesso em linha).
    signal rc_d_line  : std_logic                     := '0';
    -- Porta de dados do chip de RAM externo: avanço para a próxima palavra da linha ('1' = avança).
    signal rc_d_adv   : std_logic                     := '0';
    -- Porta de dados do chip de RAM externo: linha a escrever, barramento largo de 96 bits.
    signal rc_d_wdx   : std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
    -- Porta de dados do chip de RAM externo: acesso concluído ('1' = pronto).
    signal rc_d_ready : std_logic;
    -- Porta de dados do chip de RAM externo: dado lido.
    signal rc_d_rdata : word_st;
    -- Porta de dados do chip de RAM externo: linha lida, barramento largo de 96 bits.
    signal rc_d_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Porta de instruções do chip de RAM externo: endereço de byte do acesso.
    signal rc_i_addr  : addr_st := (others => '0');
    -- Porta de instruções do chip de RAM externo: habilitação de leitura ('1' = lê).
    signal rc_i_rden  : std_logic                     := '0';
    -- Porta de instruções do chip de RAM externo: pedido de linha inteira de cache ('1' = acesso em linha).
    signal rc_i_line  : std_logic                     := '0';
    -- Porta de instruções do chip de RAM externo: avanço para a próxima palavra da linha ('1' = avança).
    signal rc_i_adv   : std_logic                     := '0';
    -- Porta de instruções do chip de RAM externo: acesso concluído ('1' = pronto).
    signal rc_i_ready : std_logic;
    -- Porta de instruções do chip de RAM externo: dado lido.
    signal rc_i_rdata : word_st;
    -- Porta de instruções do chip de RAM externo: linha lida, barramento largo de 96 bits.
    signal rc_i_rdx   : std_logic_vector(3 * XLEN - 1 downto 0);

begin

    assert boot_memory_size_bytes mod 1024 = 0
        report "boot_memory_size_bytes deve ser múltiplo de 1 KiB"
        severity failure;

    -- ---------------------------------------------------------------------------
    -- Validação dos generics: cada regra vale no RTL e em todo platform.yaml, e a
    -- mensagem traz o nome do generic e a causa.
    -- ---------------------------------------------------------------------------

    -- A BOOT_MEMORY é endereçada por bits do endereço, então o tamanho é potência de dois.
    assert is_power_of_two(boot_memory_size_bytes)
        report "boot_memory_size_bytes deve ser potência de dois, "
               & "o endereço da BOOT_MEMORY é um corte de bits"
        severity failure;

    -- O mapa é ordenado, sem sobreposição: BOOT_MEMORY, instruções e dados.
    assert rom_end_kib >= BOOT_KIB
        report "rom_end_kib deve ser no mínimo o tamanho da BOOT_MEMORY em KiB, "
               & "a memória de instruções começa logo depois dela"
        severity failure;
    assert data_base_kib >= rom_end_kib
        report "data_base_kib deve ser no mínimo rom_end_kib, os dados não podem sobrepor as instruções"
        severity failure;
    assert ram_end_kib > data_base_kib
        report "ram_end_kib deve ser maior que data_base_kib, a memória de dados precisa de ao menos 1 KiB"
        severity failure;
    -- A janela do chip da FLASH nos roteadores cobre as instruções inteiras, senão a leitura acima dela devolveria
    -- zero.
    assert (not INSTR_PORT) or
        (D_INSTR_WINDOW_KIB >= rom_end_kib - INSTR_FIRST_KIB and I_INSTR_WINDOW_KIB >= rom_end_kib - INSTR_FIRST_KIB)
        report "a janela dos roteadores não cobre a memória de instruções inteira"
        severity failure;

    -- O núcleo lê o mapa do config_pkg da plataforma, e os genéricos do SoC (que o topo lê do pacote do mapa)
    -- têm de concordar com ele, senão o roteamento do SoC e a decodificação do núcleo divergem.
    assert shift_left(resize(to_unsigned(rom_end_kib, 32), work.config_pkg.ADDR_BITS + 1), 10)
        = work.config_pkg.INSTR_END
        report "rom_end_kib difere de INSTR_END do config_pkg"
        severity failure;
    assert shift_left(resize(to_unsigned(data_base_kib, 32), work.config_pkg.ADDR_BITS + 1), 10) =
         work.config_pkg.DATA_BASE
        report "data_base_kib difere de DATA_BASE do config_pkg"
        severity failure;
    assert shift_left(resize(to_unsigned(ram_end_kib, 32), work.config_pkg.ADDR_BITS + 1), 10)
        = work.config_pkg.DATA_END
        report "ram_end_kib difere de DATA_END do config_pkg"
        severity failure;
    assert log2_exact(boot_memory_size_bytes) = work.config_pkg.BOOT_MEMORY_BITS
        report "boot_memory_size_bytes difere de BOOT_MEMORY_BITS do config_pkg"
        severity failure;
    assert INSTR_PORT = work.config_pkg.INSTR_ON_BUS and DATA_PORT = work.config_pkg.DATA_ON_BUS
        report "instr_external e data_external diferem de INSTR_ON_BUS e DATA_ON_BUS do config_pkg"
        severity failure;
    -- A cache de instruções exige as instruções no barramento e a de dados, os dados (a regra estrita do config_pkg).
    assert (not mem_l1i) or instr_external
        report "mem_l1i exige instr_external, a cache de instruções só existe do lado do barramento"
        severity failure;
    assert (not work.config_pkg.MEM_L1I) or mem_l1i
        report "o config_pkg tem MEM_L1I, e o SoC não instancia a cache de instruções"
        severity failure;
    assert (not MEM_L1D) or data_external
        report "MEM_L1D exige data_external, a cache de dados só existe do lado do barramento"
        severity failure;
    -- As regiões alcançadas pelas caches ou pela ponte de busca cabem na janela de
    -- 2**cache_window_bits bytes. O que conta é o tamanho da região, não o endereço dela: a tag e o alias guardam os
    -- bits baixos, que não se repetem dentro de uma janela.
    assert (not INSTR_PORT) or rom_end_kib <= INSTR_FIRST_KIB + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de instruções (da base dela a rom_end_kib) não cabe na janela da busca de instruções"
        severity failure;
    assert (not (INSTR_PORT and MEM_L1D)) or rom_end_kib <= INSTR_FIRST_KIB + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de instruções (da base dela a rom_end_kib) não cabe na janela da cache de dados"
        severity failure;
    assert (not (DATA_PORT and MEM_L1D)) or ram_end_kib <= data_base_kib + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de dados (data_base_kib até ram_end_kib) não cabe na janela da cache de dados"
        severity failure;

    -- A tabela de janelas é a do interconector: alinhada, de máscara contígua e sem sobreposição, e o índice de
    -- cada periférico presente cai nela e é só dele.
    assert windows_valid(periph_bases, periph_masks) and periph_bases'length = periph_count
        report "periph_bases e periph_masks: tabela de janelas inválida (janela desalinhada, máscara não contígua, "
               & "sobreposição ou tamanho diferente de periph_count)"
        severity failure;

    -- Cada cache tem ao menos duas linhas de 128 bits e tamanho em potência de dois.
    assert (not mem_l1i) or (icache_size_bits >= 256 and is_power_of_two(icache_size_bits))
        report "icache_size_bits deve ser potência de dois de pelo menos 256 bits com mem_l1i"
        severity failure;
    assert (not MEM_L1D) or (dcache_size_bits >= 256 and is_power_of_two(dcache_size_bits))
        report "dcache_size_bits deve ser potência de dois de pelo menos 256 bits com MEM_L1D"
        severity failure;

    -- Opções que só existem dentro de uma cache não valem sem ela.
    assert MEM_L1D or (not mem_l1d_bypass)
        report "mem_l1d_bypass exige MEM_L1D, a página de desvio só existe na cache de dados"
        severity failure;
    -- Sem a cache, early_fetch_addr só muda o endereço que a BOOT_MEMORY lê: a ponte de busca segue no PC atual.
    assert fast_icache_select or (not (mem_l1i and early_fetch_addr))
        report "early_fetch_addr exige fast_icache_select, a seleção da cache sai do endereço registrado"
        severity failure;
    assert mem_l1i or (not fast_icache_select)
        report "fast_icache_select exige mem_l1i, "
               & "a seleção pelo endereço registrado só existe na cache de instruções"
        severity failure;

    -- A polaridade dos pinos da UART só tem efeito no papel de pinos.
    assert soc_uart_pins or (not (uart_tx_invert or uart_rx_invert))
        report "uart_tx_invert e uart_rx_invert exigem soc_uart_pins, "
               & "a polaridade só vale para os pinos TX e RX"
        severity failure;

    assert indices_valid
        report "clint_index, plic_index, switches_index, keys_index, display_index, uart_jtag_index, "
               & "uart_pins_index e flash_ctrl_index: um periférico presente fica fora da tabela ou dois usam o mesmo índice"
        severity failure;

    -- Um temporizador por elemento de timer_indices, cada um com a sua linha do PLIC.
    assert TIMER_IRQ_N = TIMER_N
        report "timer_indices e timer_irq_ids têm tamanhos diferentes: cada temporizador tem uma fonte do PLIC"
        severity failure;
    assert timer_indices_valid
        report "timer_indices: um temporizador fica fora da tabela de periféricos ou usa o índice de outro periférico"
        severity failure;
    assert timer_lines_valid
        report "timer_irq_ids: uma fonte passa de plic_n_sources, é linha fixa de outro periférico ou se repete"
        severity failure;

    -- Um periférico externo por elemento de ext_indices, cada um com a sua fonte do PLIC.
    assert count_of(ext_irq_ids) = count_of(ext_indices)
        report "ext_indices e ext_irq_ids têm tamanhos diferentes: cada periférico externo tem uma fonte do PLIC"
        severity failure;
    assert ext_addr_width <= plic_addr_width
        report "ext_addr_width passa da largura do endereço da janela de periféricos"
        severity failure;
    assert ext_indices_valid
        report "ext_indices: um periférico externo fica fora da tabela de periféricos ou repete o índice de outro"
        severity failure;
    assert ext_lines_valid
        report "ext_irq_ids: uma fonte passa de plic_n_sources, é linha fixa de outro periférico ou se repete"
        severity failure;

    o_retire      <= core_retire;
    if_addr_mem   <= if_addr_nx when early_fetch_addr else if_addr;
    o_if_addr     <= if_addr_mem(ADDR_BITS - 1 downto 2);
    o_if_rden     <= if_rden;
    o_imem_addr2   <= imem_addr2(ADDR_BITS - 1 downto 2);
    o_imem_rden2   <= imem_rden2;
    o_dmem_en      <= dmem_en;
    o_dmem_wren    <= dmem_wren;
    o_dmem_rden    <= dmem_rden;
    o_dmem_addr    <= dmem_addr(ADDR_BITS - 1 downto 0);
    o_dmem_wdata   <= dmem_wdata;
    o_dmem_byteena <= dmem_byteena;

    -- As respostas dos chips chegam pelas portas do SoC.
    flash_busy <= i_imem_busy;
    fc_ready   <= i_imem_ready;
    fc_rdata   <= i_imem_rdata;
    fc_rdx     <= i_imem_rdata_x;
    rc_d_ready <= i_dmemd_ready;
    rc_d_rdata <= i_dmemd_rdata;
    rc_d_rdx   <= i_dmemd_rdata_x;
    rc_i_ready <= i_dmemi_ready;
    rc_i_rdata <= i_dmemi_rdata;
    rc_i_rdx   <= i_dmemi_rdata_x;

    -- As requisições aos chips saem pelas portas do SoC.
    o_imem_addr    <= fc_addr;
    o_imem_rden    <= fc_rden;
    o_imem_line    <= fc_line;
    o_imem_advance <= fc_adv;
    o_dmemd_addr     <= rc_d_addr;
    o_dmemd_wdata    <= rc_d_wdata;
    o_dmemd_byteena  <= rc_d_be;
    o_dmemd_rden     <= rc_d_rden;
    o_dmemd_wren     <= rc_d_wren;
    o_dmemd_line     <= rc_d_line;
    o_dmemd_advance  <= rc_d_adv;
    o_dmemd_wdata_x  <= rc_d_wdx;
    o_dmemi_addr     <= rc_i_addr;
    o_dmemi_rden     <= rc_i_rden;
    o_dmemi_line     <= rc_i_line;
    o_dmemi_advance  <= rc_i_adv;

    hpm_ext_events <= flash_busy & dc_miss & ic_miss;

    gen_irq_direct : if not registered_irqs generate
    begin
        irq_timer_q    <= irq_timer;
        irq_software_q <= irq_software;
        irq_external_q <= irq_external;
    end generate gen_irq_direct;

    gen_irq_registered : if registered_irqs generate
    begin

        proc_irq_registers : process (i_clk_core) is
        begin

            if rising_edge(i_clk_core) then
                irq_timer_q    <= irq_timer;
                irq_software_q <= irq_software;
                irq_external_q <= irq_external;
            end if;

        end process proc_irq_registers;

    end generate gen_irq_registered;

    inst_core : entity work.core
        generic map (
            hpm_counters  => hpm_counters,
            hpm_width     => hpm_width,
            time_external => PRIV_M_INTERRUPTS,
            early_addr    => early_fetch_addr
        )
        port map (
            o_trap             => open,
            o_retire           => core_retire,
            o_trap_cause       => open,
            o_trap_pc          => open,
            i_clk              => i_clk_core,
            i_rst              => i_rst,
            o_if_addr          => if_addr,
            o_if_addr_nx       => if_addr_nx,
            o_if_rden          => if_rden,
            i_boot_memory_data => i_boot_data,
            i_imem_data        => i_imem_data,
            o_imem_addr2       => imem_addr2,
            o_imem_rden2       => imem_rden2,
            i_imem_data2       => i_imem_data2,
            o_dmem_addr        => dmem_addr,
            o_dmem_wdata       => dmem_wdata,
            i_dmem_rdata       => i_dmem_rdata,
            o_dmem_en          => dmem_en,
            o_dmem_wren        => dmem_wren,
            o_dmem_rden        => dmem_rden,
            o_dmem_byteena     => dmem_byteena,
            o_ext_addr         => sdram_addr,
            o_ext_wdata        => sdram_wdata,
            o_ext_byteena      => sdram_byteena,
            o_ext_rden         => sdram_rden,
            o_ext_wren         => sdram_wren,
            o_ext_is_mem       => sdram_is_mem,
            o_ex_ea            => ex_ea_nx,
            i_ext_rdata        => sdram_rdata,
            i_ext_ready        => sdram_ready,
            i_ext_error        => ext_error,
            o_mem_advance      => mem_advance,
            i_hpm_ext_events   => hpm_ext_events,
            i_irq_software     => irq_software_q,
            i_irq_timer        => irq_timer_q,
            i_mtime            => clint_mtime,
            i_irq_external     => irq_external_q,
            i_ic_data          => ic_data,
            i_ic_ready         => ic_ready,
            o_ic_sel           => ic_sel,
            o_ic_inval         => ic_inval,
            o_dc_flush         => dc_flush,
            i_dc_done          => dc_done
        );

    -- A interconexão separa a janela de periféricos e entrega o pedido de dados à cache de dados ou,
    -- sem ela, direto ao lado da memória. Existe quando há dados via porta ou interrupções (o CLINT
    -- e o controlador externo ficam na janela); sem dados via porta, o lado da memória responde zero.

    gen_data_port : if INSTR_PORT or DATA_PORT or SOC_PERIPHERALS generate
    begin

        inst_interconnect : entity work.ext_interconnect
            generic map (
                periph_count      => periph_count,
                periph_bases      => periph_bases,
                periph_masks      => periph_masks,
                periph_sizes      => window_sizes(periph_masks),
                strict_periph     => strict_periph,
                periph_addr_width => plic_addr_width,
                instr_on_bus      => INSTR_PORT,
                instr_base        => INSTR_FIRST,
                instr_last        => INSTR_LAST,
                data_on_bus       => DATA_PORT,
                data_base         => DATA_FIRST,
                data_last         => DATA_LAST,
                mem_flag          => true
            )
            port map (
                i_clk         => i_clk_core,
                i_rst         => i_rst,
                i_addr        => sdram_addr(ADDR_BITS - 1 downto 0),
                i_wdata       => sdram_wdata,
                i_byteena     => sdram_byteena,
                i_rden        => sdram_rden,
                i_wren        => sdram_wren,
                i_mem_advance => mem_advance,
                i_is_mem      => sdram_is_mem,
                o_ready       => sdram_ready,
                o_error       => ext_error,
                o_rdata       => sdram_rdata,
                o_m_addr      => m_addr,
                o_m_wdata     => m_wdata,
                o_m_byteena   => m_byteena,
                o_m_rden      => m_rden,
                o_m_wren      => m_wren,
                i_m_ready     => m_ready,
                i_m_rdata     => m_rdata,
                o_p_addr      => p_addr,
                o_p_wdata     => p_wdata,
                o_p_byteena   => p_byteena,
                o_p_we        => p_we,
                o_p_re        => p_re,
                i_p_rdata     => p_rdata
            );

    end generate gen_data_port;

    gen_no_data_port : if not (INSTR_PORT or DATA_PORT) generate
    begin
        m_ready <= '1';
        m_rdata <= (others => '0');
    end generate gen_no_data_port;

    -- Sem interconexão, nenhum endereço fora das memórias diretas do núcleo tem escravo: o acesso termina em erro.

    gen_no_interconnect : if not (INSTR_PORT or DATA_PORT or SOC_PERIPHERALS) generate
    begin
        ext_error <= sdram_rden or sdram_wren;
    end generate gen_no_interconnect;

    -- CLINT e controlador de interrupção externa, no domínio de clock do núcleo (sem sincronizador).

    gen_interrupts : if PRIV_M_INTERRUPTS generate
    begin

        inst_clint : entity work.clint
            generic map (
                tick_cycles => clint_tick_cycles
            )
            port map (
                i_clk          => i_clk_core,
                i_rst          => i_rst,
                i_data_in      => p_wdata,
                i_address      => p_addr(13 downto 0),
                i_write        => p_we(clint_index),
                o_data_out     => p_rdata(XLEN * clint_index + XLEN - 1 downto XLEN * clint_index),
                o_irq_timer    => irq_timer,
                o_irq_software => irq_software,
                o_mtime        => clint_mtime
            );

        inst_plic : entity work.plic
            generic map (
                n_sources     => plic_n_sources,
                priority_bits => plic_priority_bits,
                addr_width    => plic_addr_width
            )
            port map (
                i_clk      => i_clk_core,
                i_rst      => i_rst,
                i_sources  => irq_lines,
                i_data_in  => p_wdata,
                i_address  => p_addr,
                i_write    => p_we(plic_index),
                i_read     => p_re(plic_index),
                o_data_out => p_rdata(XLEN * plic_index + XLEN - 1 downto XLEN * plic_index),
                o_meip     => irq_external
            );

    end generate gen_interrupts;

    -- Periféricos do topo da placa: chaves e botões (GPIO), display e as duas UART. Um periférico ausente deixa
    -- a saída em zero e o dado lido da janela em zero, como uma janela sem dispositivo.

    gen_switches : if HAS_SWITCHES_ROLE generate
    begin

        inst_switches : entity work.gpio
            generic map (
                pin_count      => switches_width,
                group_count    => 1,
                member_count   => switches_width,
                group_sizes    => gpio_group_sizes(switches_width),
                group_members  => gpio_group_members(switches_width),
                pin_dirs       => (2 * switches_width - 1 downto 0 => '0'),
                pin_active_low => gpio_pin_lows(switches_width, switches_active_low)
            )
            port map (
                i_clk        => i_clk_core,
                i_rst        => i_rst,
                i_data_in    => p_wdata,
                i_address    => p_addr(3 downto 0),
                i_write      => p_we(switches_index),
                i_read       => p_re(switches_index),
                o_data_out   => p_rdata(XLEN * switches_index + XLEN - 1 downto XLEN * switches_index),
                o_irq        => irq_lines(LINE_SWITCHES),
                io_gpio_pins => io_switches
            );

    end generate gen_switches;

    gen_keys : if HAS_KEYS_ROLE generate
    begin

        inst_keys : entity work.gpio
            generic map (
                pin_count      => keys_width,
                group_count    => 1,
                member_count   => keys_width,
                group_sizes    => gpio_group_sizes(keys_width),
                group_members  => gpio_group_members(keys_width),
                pin_dirs       => (2 * keys_width - 1 downto 0 => '0'),
                pin_active_low => gpio_pin_lows(keys_width, keys_active_low)
            )
            port map (
                i_clk        => i_clk_core,
                i_rst        => i_rst,
                i_data_in    => p_wdata,
                i_address    => p_addr(3 downto 0),
                i_write      => p_we(keys_index),
                i_read       => p_re(keys_index),
                o_data_out   => p_rdata(XLEN * keys_index + XLEN - 1 downto XLEN * keys_index),
                o_irq        => irq_lines(LINE_KEYS),
                io_gpio_pins => io_keys
            );

    end generate gen_keys;

    gen_display : if HAS_DISPLAY_ROLE generate
    begin

        inst_display : entity work.seg_display
            generic map (
                digits => display_digits, active_low => display_active_low
            )
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_address   => p_addr(7 downto 0),
                i_data_in   => p_wdata,
                i_write     => p_we(display_index),
                o_rdata     => p_rdata(XLEN * display_index + XLEN - 1 downto XLEN * display_index),
                i_tck       => i_display_tck,
                i_tdi       => i_display_tdi,
                o_tdo       => o_display_tdo,
                i_ir_in     => i_display_ir_in,
                i_state_cdr => i_display_state_cdr,
                i_state_sdr => i_display_state_sdr,
                i_state_udr => i_display_state_udr,
                i_state_uir => i_display_state_uir,
                o_value     => o_display_value,
                o_fail      => o_display_fail,
                o_hex       => o_display_hex
            );

    end generate gen_display;

    -- O console é um só bloco de periférico; o backend ("jtag" ou "pinos") é a escolha da instância.

    gen_uart_jtag : if soc_uart_jtag generate
    begin

        inst_uart_jtag : entity work.console
            generic map (
                backend => "jtag"
            )
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_addr      => p_addr(7 downto 0),
                i_wdata     => p_wdata,
                i_we        => p_we(uart_jtag_index),
                i_re        => p_re(uart_jtag_index),
                o_rdata     => p_rdata(XLEN * uart_jtag_index + XLEN - 1 downto XLEN * uart_jtag_index),
                o_irq       => irq_lines(LINE_UART_JTAG),
                o_tx        => open,
                i_tck       => i_uart_tck,
                i_tdi       => i_uart_tdi,
                o_tdo       => o_uart_tdo,
                i_ir_in     => i_uart_ir_in,
                i_state_cdr => i_uart_state_cdr,
                i_state_sdr => i_uart_state_sdr,
                i_state_udr => i_uart_state_udr,
                i_state_uir => i_uart_state_uir
            );

    end generate gen_uart_jtag;

    gen_flash_ctrl : if soc_flash_ctrl generate
    begin

        inst_flash_ctrl : entity work.flash_controller
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_data_in   => p_wdata,
                i_address   => p_addr(2 downto 0),
                i_write     => p_we(flash_ctrl_index),
                i_read      => p_re(flash_ctrl_index),
                o_data_out  => p_rdata(XLEN * flash_ctrl_index + XLEN - 1 downto XLEN * flash_ctrl_index),
                o_irq       => irq_lines(LINE_FLASH),
                o_cmd_valid => o_flash_cmd_valid,
                o_cmd_op    => o_flash_cmd_op,
                o_cmd_addr  => o_flash_cmd_addr,
                i_busy      => i_flash_cmd_busy,
                i_wel       => i_flash_cmd_wel,
                i_refused   => i_flash_cmd_refused,
                i_buf_idx   => i_flash_buf_idx,
                o_buf_data  => o_flash_buf_data
            );

    end generate gen_flash_ctrl;

    gen_no_display : if not HAS_DISPLAY_ROLE generate
    begin
        o_display_tdo  <= '0';
        o_display_fail <= '0';
    end generate gen_no_display;

    gen_no_flash_ctrl : if not soc_flash_ctrl generate
    begin
        o_flash_cmd_valid <= '0';
        o_flash_cmd_op    <= (others => '0');
        o_flash_cmd_addr  <= (others => '0');
        o_flash_buf_data  <= (others => '0');
    end generate gen_no_flash_ctrl;

    -- Um temporizador por linha da tabela: cada um na sua janela (p_we, p_re e a fatia de p_rdata do índice dele) e,
    -- com fonte diferente de zero, na sua linha do PLIC.
    gen_timer : for t in timer_indices'low to timer_indices'low + TIMER_N - 1 generate
        -- Posição da fonte do PLIC deste temporizador em timer_irq_ids.
        constant IRQ_POS : natural := timer_irq_ids'low + (t - timer_indices'low);
        -- Índice da janela deste temporizador na tabela de periféricos.
        constant WINDOW  : natural := timer_indices(t);
    begin

        inst_timer : entity work.timer
            port map (
                i_clk      => i_clk_core,
                i_rst      => i_rst,
                i_data_in  => p_wdata,
                i_address  => p_addr(2 downto 0),
                i_write    => p_we(WINDOW),
                i_read     => p_re(WINDOW),
                o_data_out => p_rdata(XLEN * WINDOW + XLEN - 1 downto XLEN * WINDOW),
                o_irq      => timer_irq(t),
                o_pwm      => open
            );

        gen_wired : if timer_irq_ids(IRQ_POS) > 0 generate
        begin

            irq_lines(timer_irq_ids(IRQ_POS)) <= timer_irq(t);

        end generate gen_wired;

    end generate gen_timer;

    -- Periféricos externos: a janela vai à porta o_ext_*, e a leitura e a interrupção de cada um voltam por i_ext_*.
    o_ext_addr    <= p_addr(ext_addr_width - 1 downto 0);
    o_ext_wdata   <= p_wdata;
    o_ext_byteena <= p_byteena;

    gen_ext : for e in 0 to count_of(ext_indices) - 1 generate
        -- Índice da janela deste periférico na tabela de periféricos.
        constant WINDOW  : natural := ext_indices(ext_indices'low + e);
        -- Fonte do PLIC deste periférico.
        constant IRQ_SRC : natural := ext_irq_ids(ext_irq_ids'low + e);
    begin

        o_ext_we(e) <= p_we(WINDOW);
        o_ext_re(e) <= p_re(WINDOW);

        p_rdata(XLEN * WINDOW + XLEN - 1 downto XLEN * WINDOW) <= i_ext_rdata(XLEN * e + XLEN - 1 downto XLEN * e);

        gen_wired : if IRQ_SRC > 0 generate
        begin

            irq_lines(IRQ_SRC) <= i_ext_irq(e);

        end generate gen_wired;

    end generate gen_ext;

    gen_uart_pins : if soc_uart_pins generate
    begin

        inst_uart_pins : entity work.console
            generic map (
                backend   => "pinos",
                tx_invert => uart_tx_invert,
                rx_invert => uart_rx_invert
            )
            port map (
                i_clk   => i_clk_core,
                i_rst   => i_rst,
                i_addr  => p_addr(7 downto 0),
                i_wdata => p_wdata,
                i_we    => p_we(uart_pins_index),
                i_re    => p_re(uart_pins_index),
                o_rdata => p_rdata(XLEN * uart_pins_index + XLEN - 1 downto XLEN * uart_pins_index),
                o_irq   => irq_lines(LINE_UART),
                i_rx    => i_uart_rx,
                o_tx    => o_uart_tx,
                o_tdo   => open
            );

    end generate gen_uart_pins;

    dc_bypass <= '1' when mem_l1d_bypass and m_addr(ADDR_BITS - 1 downto 12) = bypass_page else '0';

    -- Com cache de dados, ela fica entre a interconexão e a memória.

    gen_dcache : if (INSTR_PORT or DATA_PORT) and MEM_L1D generate
    begin

        inst_dcache : entity work.dcache
            generic map (
                size_bits     => dcache_size_bits,
                window_bits   => cache_window_bits,
                write_through => true,
                write_buffer  => dcache_write_buffer,
                scratch_kib   => dcache_scratch_kib,
                scratch_base_kib => dcache_scratch_base_kib,
                hit_latency   => dcache_hit_latency,
                instr_base_kib  => BOOT_KIB,
                instr_end_kib   => rom_end_kib
            )
            port map (
                i_clk          => i_clk_core,
                i_rst          => i_rst,
                i_addr         => m_addr,
                i_addr_nx      => ex_ea_nx,
                i_wdata        => m_wdata,
                i_byteena      => m_byteena,
                i_rden         => m_rden,
                i_wren         => m_wren,
                i_mem_advance  => mem_advance,
                o_ready        => m_ready,
                o_rdata        => m_rdata,
                i_flush        => dc_flush,
                i_invalidate   => '1',
                i_inval_region => i_inval_valid,
                i_inval_first  => i_inval_first,
                i_inval_last   => i_inval_last,
                o_flush_done   => dc_done,
                o_busy         => dc_busy,
                o_miss         => dc_miss,
                i_bypass       => dc_bypass,
                o_d_addr       => dd_addr,
                o_d_wdata      => dd_wdata,
                o_d_byteena    => dd_be,
                o_d_rden       => dd_rden,
                o_d_wren       => dd_wren,
                o_d_advance    => dd_adv,
                i_d_ready      => dd_ready,
                i_d_rdata      => dd_rdata,
                o_d_line       => dd_line,
                o_d_wdata_x    => dd_wdx,
                i_d_rdata_x    => dd_rdx
            );

    end generate gen_dcache;

    -- Sem cache de dados, o pedido da interconexão segue palavra a palavra, com os endereços do mapa.

    gen_no_dcache : if (INSTR_PORT or DATA_PORT) and not MEM_L1D generate
    begin
        dd_addr  <= m_addr;
        dd_wdata <= m_wdata;
        dd_be    <= m_byteena;
        dd_rden  <= m_rden;
        dd_wren  <= m_wren;
        dd_line  <= '0';
        dd_adv   <= mem_advance;
        dd_wdx   <= (others => '0');
        m_ready  <= dd_ready;
        m_rdata  <= dd_rdata;
    end generate gen_no_dcache;

    -- Instruções via porta, com cache: a cache de instruções entre o núcleo e a memória.

    gen_icache : if INSTR_PORT and mem_l1i generate
    begin

        inst_icache : entity work.icache
            generic map (
                size_bits    => icache_size_bits,
                window_bits  => cache_window_bits,
                instr_base_kib => BOOT_KIB,
                instr_end_kib  => rom_end_kib,
                sel_from_kib => ic_select_from(fast_icache_select, BOOT_KIB),
                check_addr   => not fast_icache_select
            )
            port map (
                i_clk          => i_clk_fetch,
                i_clk_cpu      => i_clk_core,
                i_rst          => i_rst,
                i_addr         => if_addr_mem,
                i_sel          => ic_sel,
                o_ready        => ic_ready,
                o_data         => ic_data,
                i_invalidate   => ic_inval,
                i_inval_region => i_inval_valid,
                i_inval_first  => i_inval_first,
                i_inval_last   => i_inval_last,
                o_miss         => ic_miss,
                o_d_addr       => id_addr,
                o_d_rden       => id_rden,
                o_d_advance    => id_adv,
                i_d_ready      => id_ready,
                i_d_rdata      => id_rdata,
                o_d_line       => id_line,
                i_d_rdata_x    => id_rdx
            );

    end generate gen_icache;

    -- Instruções via porta, sem cache: a ponte de busca, que guarda só a linha corrente.

    gen_ifetch : if INSTR_PORT and not mem_l1i generate
    begin

        inst_ifetch : entity work.ifetch_bridge
            generic map (
                fetch_line   => true,
                window_bits  => cache_window_bits,
                instr_base_kib => BOOT_KIB,
                instr_end_kib  => rom_end_kib
            )
            port map (
                i_clk        => i_clk_core,
                i_rst        => i_rst,
                i_addr       => if_addr,
                i_sel        => ic_sel,
                o_ready      => ic_ready,
                o_data       => ic_data,
                i_invalidate => ic_inval,
                o_miss       => ic_miss,
                o_d_addr     => id_addr,
                o_d_rden     => id_rden,
                o_d_advance  => id_adv,
                i_d_ready    => id_ready,
                i_d_rdata    => id_rdata,
                o_d_line     => id_line,
                i_d_rdata_x  => id_rdx
            );

    end generate gen_ifetch;

    -- Sem a memória de instruções via porta, a face do chip de FLASH fica parada.

    gen_flash_idle : if not INSTR_PORT generate
    begin
        fc_addr <= (others => '0');
        fc_rden <= '0';
        fc_line <= '0';
        fc_adv  <= '0';
    end generate gen_flash_idle;

    -- Só a memória de dados via porta: o lado da memória dos dados fala direto com o chip de RAM.

    gen_direct_data : if DATA_PORT and not INSTR_PORT generate
    begin
        rc_d_addr  <= dd_addr;
        rc_d_wdata <= dd_wdata;
        rc_d_be    <= dd_be;
        rc_d_rden  <= dd_rden;
        rc_d_wren  <= dd_wren;
        rc_d_line  <= dd_line;
        rc_d_adv   <= dd_adv;
        rc_d_wdx   <= dd_wdx;
        dd_ready   <= rc_d_ready;
        dd_rdata   <= rc_d_rdata;
        dd_rdx     <= rc_d_rdx;
    end generate gen_direct_data;

    -- Só a memória de instruções via porta: o roteador leva os dados das instruções ao chip, e o que cai fora dela
    -- responde zero.

    gen_instr_only : if INSTR_PORT and not DATA_PORT generate
    begin
        sd_ready <= '1';
        sd_rdata <= (others => '0');
        sd_rdx   <= (others => '0');
        fa_addr  <= id_addr;
        fa_rden  <= id_rden;
        fa_line  <= id_line;
        fa_adv   <= id_adv;
        id_ready <= fa_ready;
        id_rdata <= fa_rdata;
        id_rdx   <= fa_rdx;
    end generate gen_instr_only;

    -- A memória de instruções via porta: o roteador dos dados e o árbitro entre a busca e os dados no chip de FLASH.

    gen_instr_path : if INSTR_PORT generate
    begin

        inst_router_d : entity work.mem_region_router
            generic map (
                instr_base_kib => D_INSTR_BASE_KIB,
                instr_end_kib  => D_INSTR_END_KIB,
                instr_window_kib => D_INSTR_WINDOW_KIB,
                hold_rdata   => not MEM_L1D
            )
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_addr      => dd_addr,
                i_wdata     => dd_wdata,
                i_byteena   => dd_be,
                i_rden      => dd_rden,
                i_wren      => dd_wren,
                i_line      => dd_line,
                i_wdata_x   => dd_wdx,
                i_advance   => dd_adv,
                o_ready     => dd_ready,
                o_rdata     => dd_rdata,
                o_rdata_x   => dd_rdx,
                o_s_addr    => sd_addr,
                o_s_wdata   => sd_wdata,
                o_s_byteena => sd_be,
                o_s_rden    => sd_rden,
                o_s_wren    => sd_wren,
                o_s_line    => sd_line,
                o_s_wdata_x => sd_wdx,
                o_s_advance => sd_adv,
                i_s_ready   => sd_ready,
                i_s_rdata   => sd_rdata,
                i_s_rdata_x => sd_rdx,
                o_imem_addr    => fb_addr,
                o_imem_rden    => fb_rden,
                o_imem_line    => fb_line,
                o_imem_advance => fb_adv,
                i_imem_ready   => fb_ready,
                i_imem_rdata   => fb_rdata,
                i_imem_rdata_x => fb_rdx
            );

        inst_flash_arbiter : entity work.flash_arbiter
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_a_addr    => fa_addr,
                i_a_rden    => fa_rden,
                i_a_line    => fa_line,
                i_a_advance => fa_adv,
                o_a_ready   => fa_ready,
                o_a_rdata   => fa_rdata,
                o_a_rdata_x => fa_rdx,
                i_b_addr    => fb_addr,
                i_b_rden    => fb_rden,
                i_b_line    => fb_line,
                i_b_advance => fb_adv,
                o_b_ready   => fb_ready,
                o_b_rdata   => fb_rdata,
                o_b_rdata_x => fb_rdx,
                o_addr      => fc_addr,
                o_rden      => fc_rden,
                o_line      => fc_line,
                o_advance   => fc_adv,
                i_ready     => fc_ready,
                i_rdata     => fc_rdata,
                i_rdata_x   => fc_rdx
            );

    end generate gen_instr_path;

    -- As duas memórias via porta: o roteador da busca separa as instruções do chip de RAM, e o dos dados
    -- entrega o que não é instrução ao chip.

    gen_routed : if INSTR_PORT and DATA_PORT generate
    begin

        inst_router_i : entity work.mem_region_router
            generic map (
                instr_window_kib => I_INSTR_WINDOW_KIB
            )
            port map (
                i_clk       => i_clk_core,
                i_rst       => i_rst,
                i_addr      => id_addr,
                i_wdata     => (others => '0'),
                i_byteena   => (others => '0'),
                i_rden      => id_rden,
                i_wren      => '0',
                i_line      => id_line,
                i_advance   => id_adv,
                o_ready     => id_ready,
                o_rdata     => id_rdata,
                o_rdata_x   => id_rdx,
                o_s_addr    => si_addr,
                o_s_wdata   => si_wdata,
                o_s_byteena => si_be,
                o_s_rden    => si_rden,
                o_s_wren    => si_wren,
                o_s_line    => si_line,
                o_s_wdata_x => si_wdx,
                o_s_advance => si_adv,
                i_s_ready   => si_ready,
                i_s_rdata   => si_rdata,
                i_s_rdata_x => si_rdx,
                o_imem_addr    => fa_addr,
                o_imem_rden    => fa_rden,
                o_imem_line    => fa_line,
                o_imem_advance => fa_adv,
                i_imem_ready   => fa_ready,
                i_imem_rdata   => fa_rdata,
                i_imem_rdata_x => fa_rdx
            );

        rc_d_addr  <= sd_addr;
        rc_d_wdata <= sd_wdata;
        rc_d_be    <= sd_be;
        rc_d_rden  <= sd_rden;
        rc_d_wren  <= sd_wren;
        rc_d_line  <= sd_line;
        rc_d_adv   <= sd_adv;
        rc_d_wdx   <= sd_wdx;
        sd_ready   <= rc_d_ready;
        sd_rdata   <= rc_d_rdata;
        sd_rdx     <= rc_d_rdx;

        rc_i_addr <= si_addr;
        rc_i_rden <= si_rden;
        rc_i_line <= si_line;
        rc_i_adv  <= si_adv;
        si_ready  <= rc_i_ready;
        si_rdata  <= rc_i_rdata;
        si_rdx    <= rc_i_rdx;
    end generate gen_routed;

end architecture behaviour;
