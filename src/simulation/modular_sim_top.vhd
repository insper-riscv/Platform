-- =============================================================================
-- Topo de simulação modular: as memórias e as caches do núcleo em qualquer combinação
--
-- O topo só conecta. O SoC (a entidade soc: núcleo, caches, interconector, CLINT, PLIC e periféricos)
-- fica independente de placa e de modelo de chip, e este topo lhe acrescenta o gerador de relógio e
-- os modelos de simulação dos backends de memória:
--
--   | Região        | Modelo de simulação neste topo                              |
--   | BOOT_MEMORY   | rom_simulation                                              |
--   | Instr. direta | rom_simulation de duas portas                               |
--   | Instr. no bus | flash_chip sobre um rom_simulation de armazenamento         |
--   | Dados direta  | ram_simulation                                              |
--   | Dados no bus  | ram_chip                                                    |
--
-- Um único topo, configurado por genéricos, monta o núcleo com quatro escolhas independentes: instruções
-- e dados dentro ou fora do chip (instr_on_bus e data_on_bus) e a cache de instruções e a de dados
-- (mem_l1i e mem_l1d). Uma memória que o núcleo alcança pelo barramento (com ou sem
-- cache) fica num modelo de chip simulado (flash_chip para as instruções, ram_chip para os dados), de tamanho
-- configurável; a que não é alcançada pela porta é o vetor do próprio núcleo.
--
--   ROM_PORT = instr_on_bus ou mem_l1i
--   DATA_PORT = data_on_bus ou mem_l1d
--
-- O mapa vem dos genéricos, cujo valor padrão é o do pacote modular_map_pkg, gerado do platform.yaml da
-- plataforma: a BOOT_MEMORY em [0, tamanho), as instruções logo depois dela até instr_end_kib e os dados em
-- [data_base_kib, data_end_kib); os periféricos ficam nas janelas da tabela do mesmo pacote (PERIPH_COUNT,
-- PERIPH_BASES, PERIPH_MASKS e PERIPH_SIZES). O que o projeto escolhe fica no platform.yaml da plataforma.
--
-- Todos os tamanhos são genéricos em potência de dois (bytes para as memórias, bits para as
-- caches). Os valores padrão são os da simulação do ACT4: instruções e dados de 1 MB e caches de 4 kbit.
--
-- A depuração (DBG_JTAG = PINS) entra pelos pinos de JTAG, e o trace sai pelos pinos de PIB ou pela ponte ATB; cada
-- componente de trace tem a janela dele nos generics trace_*_index, com o índice da tabela de periféricos.
--
-- Os papéis de E/S têm a largura por generic: switches_width, keys_width e display_digits (zero omite o
-- papel). A polaridade dos pinos é resolvida aqui, por generic: o SoC e os periféricos veem o programa
-- ativo em '1'.
--
-- A porta de depuração lê uma palavra do chip de RAM, pelo índice a partir do seu início, sem
-- passar pelas caches: é como o testbench vê o HTIF tohost quando ele está no chip. Quando os dados são
-- do núcleo, o testbench observa os sinais data_*, o barramento de dados da memória do núcleo; quando
-- é via porta, observa o barramento de dados do chip externo (os sinais data_ext_*).
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.modular_map_pkg.all;
use work.config_pkg.addr_st;
use work.config_pkg.word_st;
use work.config_pkg.XLEN;
use work.config_pkg.ADDR_BITS;
use work.config_pkg.DBG_TRACE_PIB_WIDTH;
use work.interconnect_pkg.all;
use work.soc_pkg.all;

entity modular_sim_top is
    generic (
        -- Imagem da BOOT_MEMORY, uma palavra de 32 bits por linha em hexadecimal.
        boot_memory_file         : string                   := "default.hex";
        -- Imagem das instruções, a partir do seu início (interna, ou o armazenamento do chip de FLASH externo).
        instr_file               : string                   := "default.hex";
        -- Imagem inicial da memória de dados (interna, ou o chip de RAM externo); vazio deixa tudo em zero.
        data_file                : string                   := "";
        -- A memória de instruções é externa (um chip fora do núcleo, alcançado pelo barramento).
        instr_on_bus             : boolean                  := MEM_INSTR_ON_BUS;
        -- A memória de dados é externa (um chip fora do núcleo, alcançada pelo barramento).
        data_on_bus              : boolean                  := MEM_DATA_ON_BUS;
        -- Tamanho da BOOT_MEMORY em bytes, uma potência de dois de pelo menos 1 KiB.
        boot_memory_size_bytes   : positive                 := BOOT_MEMORY_SIZE_BYTES;
        -- Tamanho do armazenamento das instruções em bytes, uma potência de dois.
        instr_size_bytes           : positive                 := INSTR_STORAGE_BYTES;
        -- Endereço, em KiB, que a primeira palavra do armazenamento das instruções tem (memory.instr_origin do projeto):
        -- a imagem e o armazenamento contam dele, e o tamanho do armazenamento não depende do endereço dela.
        instr_storage_origin_kib : natural                  := 0;
        -- Tamanho da memória de dados em bytes, uma potência de dois.
        data_size_bytes           : positive                 := DATA_STORAGE_BYTES;
        -- Fim exclusivo, em KiB, da memória de instruções, que começa logo depois da BOOT_MEMORY.
        instr_end_kib              : natural                  := INSTR_END_KIB;
        -- Base, em KiB, da memória de dados.
        data_base_kib            : natural                  := DATA_BASE_KIB;
        -- Fim exclusivo, em KiB, da memória de dados.
        data_end_kib              : natural                  := DATA_END_KIB;
        -- Existe cache de instruções; sem ela, a memória de instruções via porta é lida pela ponte de busca. Por
        -- padrão, a cache existe quando as instruções são externas ou o pacote a liga.
        mem_l1i                  : boolean                  := instr_on_bus or work.config_pkg.MEM_L1I;
        -- Existe cache de dados; sem ela, a memória de dados via porta é acessada direto, palavra a palavra. Segue o
        -- MEM_L1D do config_pkg, e outro valor é recusado na elaboração.
        mem_l1d                  : boolean                  := work.config_pkg.MEM_L1D;
        -- Tamanho da cache de instruções em bits, uma potência de dois (4096 é 4 kbit).
        mem_l1i_size_bits        : positive                 := 4096;
        -- Tamanho da cache de dados em bits, uma potência de dois (4096 é 4 kbit).
        mem_l1d_size_bits        : positive                 := 4096;
        -- Largura da janela de endereços das caches, em bits: a tag guarda os bits abaixo dela (26 é 64 MiB, 27 é 128
        -- MiB).
        cache_window_bits        : natural range 12 to 29   := MEM_L1I_WINDOW_BITS;
        -- Bordas até a primeira palavra do chip de instruções.
        instr_first_latency      : natural                  := 24;
        -- Bordas entre as palavras seguintes da mesma linha do chip de instruções.
        instr_next_latency       : natural                  := 4;
        -- Bordas entre o pedido e a conclusão de um acesso ao chip de RAM externo.
        data_ext_latency         : natural                  := 8;
        -- Quantidade de contadores de eventos do Zihpm (de 0 a 29), com os índices a partir de 3.
        hpm_counters             : natural range 0 to 29    := 29;
        -- Largura, em bits, de cada contador de eventos do Zihpm.
        hpm_width                : natural range 0 to 64    := 64;
        -- Ciclos de clock do núcleo por incremento do mtime do CLINT.
        clint_tick_cycles        : positive                 := 1;
        -- Índice do CLINT na tabela de periféricos: o da janela de base 0xE0000000.
        clint_index              : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 6);
        -- Índice do PLIC na tabela de periféricos: o da janela de base 0xF0000000.
        plic_index               : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 7);
        -- Há um funil de trace entre o codificador e o destino (com DBG_TRACE).
        soc_trace_funnel         : boolean                  := false;
        -- Índice da janela do codificador de trace.
        trace_te_index           : natural                  := 0;
        -- Índice da janela do destino de trace em RAM.
        trace_ram_index          : natural                  := 0;
        -- Índice da janela do funil de trace.
        trace_funnel_index       : natural                  := 0;
        -- Índice da janela do destino de trace nos pinos.
        trace_pib_index          : natural                  := 0;
        -- Índice da janela da ponte ATB.
        trace_atb_index          : natural                  := 0;
        -- Fonte do PLIC da UART via pinos; zero a deixa sem linha.
        uart_pins_irq_id         : natural                  := LINE_UART;
        -- Fonte do PLIC da UART via JTAG; zero a deixa sem linha.
        uart_jtag_irq_id         : natural                  := LINE_UART_JTAG;
        -- Fonte do PLIC das chaves; zero as deixa sem linha.
        switches_irq_id          : natural                  := LINE_SWITCHES;
        -- Fonte do PLIC dos botões; zero os deixa sem linha.
        keys_irq_id              : natural                  := LINE_KEYS;
        -- Número de fontes do PLIC: no mínimo 6 e as dos temporizadores do mapa (TIMER_IRQ_IDS); o SoC recebe ao menos a
        -- maior fonte dos periféricos acima.
        plic_n_sources           : positive range 6 to 1023 := max_of(6, TIMER_IRQ_IDS);
        -- Largura da prioridade e do limiar do PLIC, em bits.
        plic_priority_bits       : positive range 1 to 32   := 3;
        -- Largura do endereço de palavra da janela do PLIC (a janela tem 2**(plic_addr_width + 2) bytes).
        plic_addr_width          : positive range 20 to 26  := 20;
        -- Temporizadores de uso geral do mapa (TIMER_INDICES e TIMER_IRQ_IDS), cada um com a interrupção de overflow
        -- na sua fonte do PLIC; falso não instancia nenhum.
        soc_timer                : boolean                  := false;
        -- Chaves SW da placa, num bloco GPIO (plataformas da FPGA).
        soc_switches             : boolean                  := false;
        -- Índice das chaves na tabela de periféricos: o da janela de base 0x90000000.
        switches_index           : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 1);
        -- Número de chaves; zero omite o papel.
        switches_width           : natural range 0 to 32    := 10;
        -- Chaves ativas em nível baixo no pino.
        switches_active_low      : boolean                  := false;
        -- Botões KEY da placa, num bloco GPIO (plataformas da FPGA).
        soc_keys                 : boolean                  := false;
        -- Índice dos botões na tabela de periféricos: o da janela de base 0xA0000000.
        keys_index               : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 2);
        -- Número de botões; zero omite o papel.
        keys_width               : natural range 0 to 32    := 4;
        -- Botões ativos em nível baixo no pino.
        keys_active_low          : boolean                  := false;
        -- Displays de 7 segmentos (plataformas da FPGA).
        soc_display              : boolean                  := false;
        -- Índice do display na tabela de periféricos: o da janela de base 0xD0000000.
        display_index            : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 5);
        -- Número de dígitos do display; zero omite o papel.
        display_digits           : natural range 0 to 8     := 6;
        -- Segmentos acesos em nível baixo no pino.
        display_active_low       : boolean                  := true;
        -- UART cuja outra ponta é o hospedeiro no JTAG.
        soc_uart_jtag            : boolean                  := false;
        -- Índice da UART via JTAG na tabela de periféricos: o da janela de base 0xC0000000.
        uart_jtag_index          : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 4);
        -- UART cuja outra ponta são dois pinos (TX e RX) da placa.
        soc_uart_pins            : boolean                  := false;
        -- Índice da UART via pinos na tabela de periféricos: o da janela de base 0xB0000000.
        uart_pins_index          : natural                  := default_window_index(addr_array_t(PERIPH_BASES), 3);
        -- Polaridade do pino de transmissão do console em pinos.
        uart_tx_invert           : boolean                  := false;
        -- Polaridade do pino de recepção do console em pinos.
        uart_rx_invert           : boolean                  := false
    );
    port (
        -- Clock base; um gerador o divide por três para os estágios do núcleo.
        i_clk            : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst            : in    std_logic                     := '0';
        -- Índice da palavra do chip de RAM externo que a porta de depuração lê.
        i_dbg_word_addr  : in    std_logic_vector(23 downto 0) := (others => '0');
        -- Palavra do chip de RAM externo no índice de i_dbg_word_addr.
        o_dbg_word_data  : out   word_st;
        -- Habilita geral da memória de dados interna do núcleo (estágio MEM).
        o_dmem_en        : out   std_logic;
        -- Habilita de escrita da memória de dados interna do núcleo.
        o_dmem_wren      : out   std_logic;
        -- Endereço de byte do acesso à memória de dados interna do núcleo.
        o_dmem_addr      : out   addr_st;
        -- Dado de escrita da memória de dados interna do núcleo.
        o_dmem_wdata     : out   word_st;
        -- Habilita de bytes da escrita na memória de dados interna do núcleo.
        o_dmem_byteena   : out   std_logic_vector(3 downto 0);
        -- Chaves SW (pinos do GPIO); o testbench as conduz.
        io_sw            : inout std_logic_vector(switches_width - 1 downto 0);
        -- Botões KEY (pinos do GPIO); o testbench os conduz.
        io_key           : inout std_logic_vector(keys_width - 1 downto 0);
        -- Segmentos dos displays, o dígito 0 nos bits 6:0 (polaridade de display_active_low).
        o_display_hex    : out   std_logic_vector(7 * display_digits - 1 downto 0);
        -- Valor do registrador do display, quatro bits por dígito.
        o_display_value  : out   std_logic_vector(4 * display_digits - 1 downto 0);
        -- Virtual JTAG da UART via JTAG: clock da cadeia.
        i_uart_tck       : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: dado vindo do hospedeiro.
        i_uart_tdi       : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: dado para o hospedeiro.
        o_uart_tdo       : out   std_logic;
        -- Virtual JTAG da UART via JTAG: registrador de instrução.
        i_uart_ir_in     : in    std_logic_vector(1 downto 0)  := "00";
        -- Virtual JTAG da UART via JTAG: estado Capture-DR.
        i_uart_state_cdr : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Shift-DR.
        i_uart_state_sdr : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Update-DR.
        i_uart_state_udr : in    std_logic                     := '0';
        -- Virtual JTAG da UART via JTAG: estado Update-IR.
        i_uart_state_uir : in    std_logic                     := '0';
        -- Linha serial de recepção da UART via pinos.
        i_uart_rx        : in    std_logic                     := '1';
        -- Interrupção não mascarável do núcleo (Smrnmi), de nível.
        i_nmi            : in    std_logic                     := '0';
        -- Linha serial de transmissão da UART via pinos.
        o_uart_tx        : out   std_logic;
        -- JTAG da depuração: clock de teste.
        i_jtag_tck       : in    std_logic                     := '0';
        -- JTAG da depuração: seleção de modo de teste.
        i_jtag_tms       : in    std_logic                     := '1';
        -- JTAG da depuração: dado serial de entrada.
        i_jtag_tdi       : in    std_logic                     := '0';
        -- JTAG da depuração: reset de teste, ativo em '0'.
        i_jtag_trst_n    : in    std_logic                     := '1';
        -- JTAG da depuração: dado serial de saída.
        o_jtag_tdo       : out   std_logic;
        -- Trace nos pinos: relógio.
        o_trc_clk        : out   std_logic;
        -- Trace nos pinos: dados.
        o_trc_data       : out   std_logic_vector(maximum(DBG_TRACE_PIB_WIDTH, 1) - 1 downto 0);
        -- Ponte ATB: ATVALID.
        o_atvalid        : out   std_logic;
        -- Ponte ATB: ATREADY.
        i_atready        : in    std_logic                     := '1';
        -- Ponte ATB: ATDATA.
        o_atdata         : out   std_logic_vector(31 downto 0);
        -- Ponte ATB: ATBYTES.
        o_atbytes        : out   std_logic_vector(1 downto 0);
        -- Ponte ATB: ATID.
        o_atid           : out   std_logic_vector(6 downto 0)
    );
end entity modular_sim_top;

architecture behaviour of modular_sim_top is

    -- A memória de instruções é alcançada pela porta do núcleo: está fora do chip ou atrás da cache de instruções.
    constant ROM_PORT : boolean := instr_on_bus or mem_l1i;
    -- A memória de dados é alcançada pela porta do núcleo: está fora do chip ou atrás da cache de dados.
    constant DATA_PORT : boolean := data_on_bus or mem_l1d;

    -- Clock da busca de instrução, primeira fase do gerador de clock.
    signal pll_clk_if      : std_logic;
    -- Clock dos estágios ID, EX e MEM, segunda fase do gerador de clock.
    signal pll_clk_idexmem : std_logic;
    -- Clock do estágio de escrita (WB), terceira fase do gerador de clock, que o SoC não usa.
    signal pll_clk_wb      : std_logic;

    -- Busca de instrução: endereço de palavra e habilitação, para a BOOT_MEMORY e a memória de instruções interna.
    signal if_addr          : std_logic_vector(ADDR_BITS - 3 downto 0);
    -- Habilitação de leitura da busca de instrução ('1' = lê).
    signal if_rden          : std_logic;
    -- Palavra de instrução lida da BOOT_MEMORY.
    signal boot_memory_data : word_st;
    -- Palavra de instrução lida da memória de instruções interna.
    signal flash_data       : word_st := (others => '0');
    -- Endereço do chip de FLASH contado da primeira palavra do armazenamento.
    signal flash_chip_addr   : addr_st;
    -- Endereço de palavra da busca na memória de instruções interna, contado do armazenamento.
    signal flash_if_offset   : std_logic_vector(ADDR_BITS - 3 downto 0);
    -- Endereço de palavra do dado na memória de instruções interna, contado do armazenamento.
    signal flash_data_offset : std_logic_vector(ADDR_BITS - 3 downto 0);
    -- Endereço de palavra da segunda porta da memória de instruções interna (estágio MEM).
    signal flash_addr2      : std_logic_vector(ADDR_BITS - 3 downto 0);
    -- Habilitação de leitura da segunda porta da memória de instruções interna ('1' = lê).
    signal flash_rden2      : std_logic;
    -- Palavra de dado lida da segunda porta da memória de instruções interna (estágio MEM).
    signal flash_data2      : word_st := (others => '0');

    -- memória de dados interna do núcleo.
    signal data_addr    : addr_st;
    -- Dado de escrita na memória de dados do núcleo.
    signal data_wdata   : word_st;
    -- Dado lido da memória de dados entregue ao núcleo.
    signal data_rdata   : word_st := (others => '0');
    -- Habilitação geral da memória de dados do núcleo (estágio MEM).
    signal data_en      : std_logic;
    -- Habilitação de escrita da memória de dados do núcleo ('1' = escreve).
    signal data_wren    : std_logic;
    -- Habilitação de leitura da memória de dados do núcleo ('1' = lê).
    signal data_rden    : std_logic;
    -- Habilitação de bytes da escrita na memória de dados do núcleo.
    signal data_byteena : std_logic_vector(3 downto 0);
    -- Leitura dos dados habilitada pelo núcleo e pelo enable geral ('1' = lê).
    signal data_re_gated : std_logic;
    -- Escrita nos dados habilitada pelo núcleo e pelo enable geral ('1' = escreve).
    signal data_we_gated : std_logic;

    -- Chip de FLASH: endereço de byte do acesso.
    signal fc_addr                        : addr_st;
    -- Chip de FLASH: habilitação de leitura ('1' = lê).
    signal fc_rden                        : std_logic;
    -- Chip de FLASH: pedido de linha inteira de cache ('1' = acesso em linha).
    signal fc_line                        : std_logic;
    -- Chip de FLASH: avanço para a próxima palavra da linha ('1' = avança).
    signal fc_adv                         : std_logic;
    -- Chip de FLASH: acesso concluído ('1' = pronto).
    signal fc_ready                       : std_logic                     := '0';
    -- Chip de FLASH: ocupado com um acesso ('1' = ocupado).
    signal fc_busy                        : std_logic                     := '0';
    -- Chip de FLASH: palavra lida.
    signal fc_rdata                       : word_st := (others => '0');
    -- Chip de FLASH: linha lida, barramento largo de 96 bits.
    signal fc_rdx                         : std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
    -- Endereço de byte do armazenamento do chip de FLASH.
    signal flash_mem_addr : addr_st;
    -- Dado lido do armazenamento do chip de FLASH.
    signal flash_mem_data : word_st;

    -- Chip de RAM, porta de dados: endereço de byte do acesso.
    signal data_ext_addr : addr_st;
    -- Chip de RAM, porta de dados: dado de escrita.
    signal data_ext_wdata : word_st;
    -- Chip de RAM, porta de dados: habilitação de bytes da escrita.
    signal data_ext_byteena : std_logic_vector(3 downto 0);
    -- Chip de RAM, porta de dados: habilitação de leitura ('1' = lê).
    signal data_ext_rden : std_logic;
    -- Chip de RAM, porta de dados: habilitação de escrita ('1' = escreve).
    signal data_ext_wren : std_logic;
    -- Chip de RAM, porta de dados: pedido de linha inteira de cache ('1' = acesso em linha).
    signal data_ext_line : std_logic;
    -- Chip de RAM, porta de dados: avanço para a próxima palavra da linha ('1' = avança).
    signal data_ext_advance : std_logic;
    -- Chip de RAM, porta de dados: linha a escrever, barramento largo de 96 bits.
    signal data_ext_wdata_x : std_logic_vector(3 * XLEN - 1 downto 0);
    -- Chip de RAM, porta de dados: acesso concluído ('1' = pronto).
    signal data_ext_ready : std_logic                 := '0';
    -- Chip de RAM, porta de dados: palavra lida.
    signal data_ext_rdata : word_st := (others => '0');
    -- Chip de RAM, porta de dados: linha lida, barramento largo de 96 bits.
    signal data_ext_rdata_x : std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');
    -- Chip de RAM, porta de instruções: endereço de byte do acesso.
    signal instr_ext_addr : addr_st;
    -- Chip de RAM, porta de instruções: habilitação de leitura ('1' = lê).
    signal instr_ext_rden : std_logic;
    -- Chip de RAM, porta de instruções: pedido de linha inteira de cache ('1' = acesso em linha).
    signal instr_ext_line : std_logic;
    -- Chip de RAM, porta de instruções: avanço para a próxima palavra da linha ('1' = avança).
    signal instr_ext_advance : std_logic;
    -- Chip de RAM, porta de instruções: acesso concluído ('1' = pronto).
    signal instr_ext_ready : std_logic                := '0';
    -- Chip de RAM, porta de instruções: palavra lida.
    signal instr_ext_rdata : word_st := (others => '0');
    -- Chip de RAM, porta de instruções: linha lida, barramento largo de 96 bits.
    signal instr_ext_rdata_x : std_logic_vector(3 * XLEN - 1 downto 0) := (others => '0');

begin

    -- O SoC lê a cache de dados do config_pkg; a que este topo supõe (DATA_PORT, o modelo do chip) tem de ser a mesma.
    assert mem_l1d = work.config_pkg.MEM_L1D
        report "mem_l1d difere de MEM_L1D do config_pkg"
        severity failure;

    -- Endereços dentro do armazenamento das instruções: o do SoC menos o da primeira palavra dele.
    flash_chip_addr   <= std_logic_vector(unsigned(fc_addr)
        - shift_left(to_unsigned(instr_storage_origin_kib, ADDR_BITS), 10));
    flash_if_offset   <= std_logic_vector(unsigned(if_addr)
        - shift_left(to_unsigned(instr_storage_origin_kib, ADDR_BITS - 2), 8));
    flash_data_offset <= std_logic_vector(unsigned(flash_addr2)
        - shift_left(to_unsigned(instr_storage_origin_kib, ADDR_BITS - 2), 8));

    data_re_gated <= data_rden and data_en;
    data_we_gated <= data_wren and data_en;

    inst_pll : entity work.clk_gen_3way
        port map (
            i_clk  => i_clk,
            i_rst  => i_rst,
            o_clk0 => pll_clk_if,
            o_clk1 => pll_clk_idexmem,
            o_clk2 => pll_clk_wb
        );

    inst_soc : entity work.soc
        generic map (
            boot_memory_size_bytes => boot_memory_size_bytes,
            instr_end_kib            => instr_end_kib,
            data_base_kib          => data_base_kib,
            data_end_kib            => data_end_kib,
            instr_on_bus           => instr_on_bus,
            data_on_bus            => data_on_bus,
            periph_count           => PERIPH_COUNT,
            periph_bases           => addr_array_t(PERIPH_BASES),
            periph_masks           => addr_array_t(PERIPH_MASKS),
            strict_periph          => STRICT_PERIPH,
            mem_l1i                => mem_l1i,
            mem_l1i_size_bits      => mem_l1i_size_bits,
            mem_l1d_size_bits      => mem_l1d_size_bits,
            cache_window_bits      => cache_window_bits,
            hpm_counters           => hpm_counters,
            hpm_width              => hpm_width,
            clint_tick_cycles      => clint_tick_cycles,
            clint_index            => clint_index,
            plic_index             => plic_index,
            plic_n_sources         => max_of(
                plic_n_sources, (uart_pins_irq_id, uart_jtag_irq_id, switches_irq_id, keys_irq_id)
            ),
            plic_priority_bits     => plic_priority_bits,
            plic_addr_width        => plic_addr_width,
            timer_indices          => only_if(soc_timer, TIMER_INDICES),
            timer_irq_ids          => only_if(soc_timer, TIMER_IRQ_IDS),
            soc_switches           => soc_switches,
            switches_index         => switches_index,
            switches_width         => switches_width,
            switches_active_low    => switches_active_low,
            soc_keys               => soc_keys,
            keys_index             => keys_index,
            keys_width             => keys_width,
            keys_active_low        => keys_active_low,
            soc_display            => soc_display,
            display_index          => display_index,
            display_digits         => display_digits,
            display_active_low     => display_active_low,
            soc_uart_jtag          => soc_uart_jtag,
            uart_jtag_index        => uart_jtag_index,
            soc_uart_pins          => soc_uart_pins,
            uart_pins_index        => uart_pins_index,
            uart_tx_invert         => uart_tx_invert,
            uart_rx_invert         => uart_rx_invert,
            uart_pins_irq_id       => uart_pins_irq_id,
            uart_jtag_irq_id       => uart_jtag_irq_id,
            switches_irq_id        => switches_irq_id,
            keys_irq_id            => keys_irq_id,
            soc_trace_funnel       => soc_trace_funnel,
            trace_te_index         => trace_te_index,
            trace_ram_index        => trace_ram_index,
            trace_funnel_index     => trace_funnel_index,
            trace_pib_index        => trace_pib_index,
            trace_atb_index        => trace_atb_index
        )
        port map (
            i_jtag_tck        => i_jtag_tck,
            i_jtag_tms        => i_jtag_tms,
            i_jtag_tdi        => i_jtag_tdi,
            i_jtag_trst_n     => i_jtag_trst_n,
            o_jtag_tdo        => o_jtag_tdo,
            o_trc_clk         => o_trc_clk,
            o_trc_data        => o_trc_data,
            o_atvalid         => o_atvalid,
            i_atready         => i_atready,
            o_atdata          => o_atdata,
            o_atbytes         => o_atbytes,
            o_atid            => o_atid,
            i_clk_core        => pll_clk_idexmem,
            i_clk_fetch       => pll_clk_if,
            i_rst             => i_rst,
            o_retire          => open,
            o_if_addr         => if_addr,
            o_if_rden         => if_rden,
            i_boot_data       => boot_memory_data,
            i_imem_data       => flash_data,
            o_imem_addr2      => flash_addr2,
            o_imem_rden2      => flash_rden2,
            i_imem_data2      => flash_data2,
            o_dmem_en         => data_en,
            o_dmem_wren       => data_wren,
            o_dmem_rden       => data_rden,
            o_dmem_addr       => data_addr,
            o_dmem_wdata      => data_wdata,
            o_dmem_byteena    => data_byteena,
            i_dmem_rdata      => data_rdata,
            o_imem_addr       => fc_addr,
            o_imem_rden       => fc_rden,
            o_imem_line       => fc_line,
            o_imem_advance    => fc_adv,
            i_imem_ready      => fc_ready,
            i_imem_busy       => fc_busy,
            i_imem_rdata      => fc_rdata,
            i_imem_rdata_x    => fc_rdx,
            o_dmemd_addr      => data_ext_addr,
            o_dmemd_wdata     => data_ext_wdata,
            o_dmemd_byteena   => data_ext_byteena,
            o_dmemd_rden      => data_ext_rden,
            o_dmemd_wren      => data_ext_wren,
            o_dmemd_line      => data_ext_line,
            o_dmemd_advance   => data_ext_advance,
            o_dmemd_wdata_x   => data_ext_wdata_x,
            i_dmemd_ready     => data_ext_ready,
            i_dmemd_rdata     => data_ext_rdata,
            i_dmemd_rdata_x   => data_ext_rdata_x,
            o_dmemi_addr      => instr_ext_addr,
            o_dmemi_rden      => instr_ext_rden,
            o_dmemi_line      => instr_ext_line,
            o_dmemi_advance   => instr_ext_advance,
            i_dmemi_ready     => instr_ext_ready,
            i_dmemi_rdata     => instr_ext_rdata,
            i_dmemi_rdata_x   => instr_ext_rdata_x,
            io_switches       => io_sw,
            io_keys           => io_key,
            o_display_hex     => o_display_hex,
            o_display_value   => o_display_value,
            i_uart_tck        => i_uart_tck,
            i_uart_tdi        => i_uart_tdi,
            o_uart_tdo        => o_uart_tdo,
            i_uart_ir_in      => i_uart_ir_in,
            i_uart_state_cdr  => i_uart_state_cdr,
            i_uart_state_sdr  => i_uart_state_sdr,
            i_uart_state_udr  => i_uart_state_udr,
            i_uart_state_uir  => i_uart_state_uir,
            i_uart_rx         => i_uart_rx,
            i_nmi             => i_nmi,
            o_uart_tx         => o_uart_tx
        );

    o_dmem_en      <= data_en;
    o_dmem_wren    <= data_wren;
    o_dmem_addr    <= data_addr;
    o_dmem_wdata   <= data_wdata;
    o_dmem_byteena <= data_byteena;

    inst_boot_memory : entity work.rom_simulation
        generic map (
            addr_bits => ADDR_BITS - 2, init_file => boot_memory_file, size_bytes => boot_memory_size_bytes
        )
        port map (
            i_addr => if_addr,
            i_clk  => pll_clk_if,
            i_re   => if_rden,
            o_data => boot_memory_data
        );

    -- Memória de instruções do núcleo, com duas portas, uma para instruções e outra para dados.

    gen_rom_internal : if not ROM_PORT generate
    begin

        inst_flash : entity work.rom_simulation
            generic map (
                addr_bits => ADDR_BITS - 2, init_file => instr_file, size_bytes => instr_size_bytes
            )
            port map (
                i_addr  => flash_if_offset,
                i_clk   => pll_clk_if,
                i_re    => if_rden,
                o_data  => flash_data,
                i_addr2 => flash_data_offset,
                i_clk2  => pll_clk_idexmem,
                i_re2   => flash_rden2,
                o_data2 => flash_data2
            );

    end generate gen_rom_internal;

    -- memória de dados do núcleo.

    gen_ram_internal : if not DATA_PORT generate
    begin

        inst_ram : entity work.ram_simulation
            generic map (
                addr_bits => ADDR_BITS - 2, size_bytes => data_size_bytes, init_file => data_file
            )
            port map (
                i_addr     => data_addr(ADDR_BITS - 1 downto 2),
                i_mask     => data_byteena,
                i_clk      => pll_clk_idexmem,
                i_data_in  => data_wdata,
                i_re_ram   => data_re_gated,
                i_we_ram   => data_we_gated,
                i_en_ram   => data_en,
                o_data_out => data_rdata
            );

    end generate gen_ram_internal;

    -- O chip de FLASH e o seu armazenamento, quando as instruções são alcançadas pela porta.

    gen_rom_chip : if ROM_PORT generate
    begin

        inst_flash_chip : entity work.flash_chip
            generic map (
                first_latency => instr_first_latency,
                next_latency  => instr_next_latency,
                size_bytes    => instr_size_bytes
            )
            port map (
                i_clk      => pll_clk_idexmem,
                i_rst      => i_rst,
                i_addr     => flash_chip_addr,
                i_rden     => fc_rden,
                i_line     => fc_line,
                i_advance  => fc_adv,
                o_ready    => fc_ready,
                o_busy     => fc_busy,
                o_rdata    => fc_rdata,
                o_rdata_x  => fc_rdx,
                o_mem_addr => flash_mem_addr,
                i_mem_data => flash_mem_data
            );

        inst_flash_storage : entity work.rom_simulation
            generic map (
                addr_bits => ADDR_BITS - 2, init_file => instr_file, size_bytes => instr_size_bytes
            )
            port map (
                i_addr => flash_mem_addr(ADDR_BITS - 1 downto 2),
                i_clk  => pll_clk_idexmem,
                i_re   => '1',
                o_data => flash_mem_data
            );

    end generate gen_rom_chip;

    -- O chip de RAM, quando os dados são alcançados pela porta.

    gen_ext_ram : if DATA_PORT generate
    begin

        inst_ext_ram : entity work.ram_chip
            generic map (
                init_file  => data_file,
                latency    => data_ext_latency,
                size_bytes => data_size_bytes,
                base_kib   => data_base_kib mod 65536
            )
            port map (
                i_clk           => pll_clk_idexmem,
                i_rst           => i_rst,
                i_addr          => data_ext_addr,
                i_wdata         => data_ext_wdata,
                i_byteena       => data_ext_byteena,
                i_rden          => data_ext_rden,
                i_wren          => data_ext_wren,
                i_mem_advance   => data_ext_advance,
                o_ready         => data_ext_ready,
                o_rdata         => data_ext_rdata,
                i_line          => data_ext_line,
                i_wdata_x       => data_ext_wdata_x,
                i_byteena_x     => (others => '1'),
                o_rdata_x       => data_ext_rdata_x,
                i_ins_addr      => instr_ext_addr,
                i_ins_rden      => instr_ext_rden,
                i_ins_advance   => instr_ext_advance,
                o_ins_ready     => instr_ext_ready,
                o_ins_rdata     => instr_ext_rdata,
                i_ins_line      => instr_ext_line,
                o_ins_rdata_x   => instr_ext_rdata_x,
                o_init_done     => open,
                i_dbg_word_addr => i_dbg_word_addr,
                o_dbg_word_data => o_dbg_word_data
            );

    end generate gen_ext_ram;

    gen_no_ext_ram : if not DATA_PORT generate
    begin
        o_dbg_word_data <= (others => '0');
    end generate gen_no_ext_ram;

end architecture behaviour;
