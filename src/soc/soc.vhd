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
-- A entidade só valida os generics e liga os blocos, com os sinais entre eles em records (soc_pkg):
--
--   | Bloco             | Conteúdo                                                                |
--   | soc_tile          | núcleo, interconexão de dados, L1I e L1D (um por hart)                  |
--   | soc_memory        | roteadores, árbitro e ponte de busca                                    |
--   | soc_interrupts    | CLINT e PLIC                                                            |
--   | soc_peripherals   | GPIO, display, UARTs, controlador de FLASH, temporizadores e externos   |
--   | soc_debug         | Debug Module e JTAG (DBG_MODULE e DBG_JTAG)                             |
--   | soc_trace         | codificador, funil e destino do trace (DBG_TRACE e DBG_TRACE_SINK)      |
--
--   instr_on_bus = instruções no barramento (MEM_INSTR_ON_BUS do config_pkg)
--   data_on_bus = dados no barramento (MEM_DATA_ON_BUS do config_pkg)
--
-- Uma cache só existe do lado do protocolo do barramento: a de instruções exige instr_on_bus e a de dados,
-- data_on_bus (a regra do check_config do config_pkg). O núcleo conhece só a BOOT_MEMORY, a memória de instruções e a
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
-- de mapa), e o SoC liga cada um pelo índice dele na tabela (os generics *_index). A fonte do PLIC de cada um
-- também é generic (*_irq_id, timer_irq_ids e ext_irq_ids), e um periférico novo entra por ext_indices e
-- ext_irq_ids, sem editar o SoC. Os papéis de
-- E/S têm a largura por generic (switches_width, keys_width e display_digits), e um papel de largura zero é
-- omitido. A polaridade dos pinos é um generic por papel,
-- resolvido por quem instancia o SoC; o periférico vê sempre o programa ativo em '1'.
--
-- O Debug Module pede em ndmreset o reinício de tudo menos dele: o SoC junta o pedido ao i_rst em todos os outros
-- blocos. Os modelos de chip e os periféricos externos do topo não o recebem.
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
use work.rhti_pkg.all;
use work.interconnect_pkg.all;
use work.soc_pkg.all;

entity soc is
    generic (
        -- Tamanho da BOOT_MEMORY em bytes, uma potência de dois de pelo menos 1 KiB.
        boot_memory_size_bytes  : positive;
        -- Fim exclusivo, em KiB, da memória de instruções, que começa logo depois da BOOT_MEMORY.
        instr_end_kib             : natural;
        -- Base, em KiB, da memória de dados.
        data_base_kib           : natural;
        -- Fim exclusivo, em KiB, da memória de dados.
        data_end_kib             : natural;
        -- A memória de instruções é alcançada pelo barramento, um chip fora do núcleo (MEM_INSTR_ON_BUS do mapa).
        instr_on_bus            : boolean                       := false;
        -- A memória de dados é alcançada pelo barramento, um chip fora do núcleo (MEM_DATA_ON_BUS do mapa).
        data_on_bus              : boolean                       := false;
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
        mem_l1i_size_bits       : positive                      := 4096;
        -- Tamanho da cache de dados em bits, uma potência de dois (4096 é 4 kbit).
        mem_l1d_size_bits       : positive                      := 4096;
        -- Palavras da fila de escrita da cache de dados (0 não tem fila); exige a escrita direta, que o SoC sempre usa.
        mem_l1d_write_buffer    : natural                       := 0;
        -- Tamanho em KiB da memória interna da cache de dados, uma potência de dois (0 não tem).
        mem_l1d_scratch_kib     : natural range 0 to 256        := 0;
        -- Base em KiB da memória interna da cache de dados, um múltiplo do tamanho dela.
        mem_l1d_scratch_base_kib : natural                     := 0;
        -- Clocks de um acerto da cache de dados, 1 ou 2: com 1 a cache lê as RAMs um ciclo antes, com o endereço
        -- efetivo que o estágio EX entrega (o_ex_ea do núcleo); 2 é o comportamento sem a leitura adiantada.
        mem_l1d_hit_latency     : natural range 1 to 2          := 2;
        -- Largura da janela de endereços das caches, em bits: a tag guarda os bits abaixo dela (26 é 64 MiB, 27 é 128
        -- MiB); MEM_L1I_WINDOW_BITS e MEM_L1D_WINDOW_BITS do pacote de mapa têm o mesmo valor. Com ADDR_BITS
        -- abaixo de 26 o mapa entrega ADDR_BITS, e as caches recebem 26, que elas limitam ao endereço.
        cache_window_bits       : natural range 12 to 29        := 26;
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
        -- Número de fontes do PLIC, no mínimo a maior fonte dos periféricos presentes.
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
        fast_mem_l1i_select     : boolean                       := false;
        -- As memórias de instrução (BOOT_MEMORY, memória de instruções interna e a cache de instruções) leem o endereço
        -- do PC do ciclo seguinte (o_if_addr_nx do núcleo) na mesma borda do clock do núcleo, no lugar do PC atual numa
        -- borda adiantada: o laço do PC até a cache deixa de depender da fase do clock de busca, que tem de ter a fase
        -- do núcleo. A instrução do alvo de um desvio, salto ou exceção chega um ciclo depois. Sem cache de instruções
        -- vale para a BOOT_MEMORY e a memória de instruções interna.
        early_fetch_addr        : boolean                       := false;
        -- A última página de 4 KiB da memória de dados (bits ADDR_BITS-1:12 em mem_l1d_bypass_page) nunca é guardada
        -- na cache de dados: ali ficam as palavras que o hospedeiro compartilha com o programa.
        mem_l1d_bypass          : boolean                       := false;
        -- Página de 4 KiB, bits 31:12 do endereço, que a cache de dados não guarda com mem_l1d_bypass.
        mem_l1d_bypass_page     : std_logic_vector(ADDR_BITS - 13 downto 0) := (others => '0');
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
        uart_rx_invert          : boolean                       := false;
        -- Fonte do PLIC da UART via pinos; zero a deixa sem linha.
        uart_pins_irq_id        : natural                       := LINE_UART;
        -- Fonte do PLIC da UART via JTAG; zero a deixa sem linha.
        uart_jtag_irq_id        : natural                       := LINE_UART_JTAG;
        -- Fonte do PLIC das chaves; zero as deixa sem linha.
        switches_irq_id         : natural                       := LINE_SWITCHES;
        -- Fonte do PLIC dos botões; zero os deixa sem linha.
        keys_irq_id             : natural                       := LINE_KEYS;
        -- Fonte do PLIC do controlador de FLASH; zero o deixa sem linha.
        flash_ctrl_irq_id       : natural                       := LINE_FLASH;
        -- Há um funil de trace entre o codificador e o destino (com DBG_TRACE).
        soc_trace_funnel        : boolean                       := false;
        -- Índice da janela do codificador de trace na tabela de periféricos (com DBG_TRACE).
        trace_te_index          : natural                       := 0;
        -- Índice da janela do destino de trace em RAM (com DBG_TRACE_SINK = RAM).
        trace_ram_index         : natural                       := 0;
        -- Índice da janela do funil de trace (com soc_trace_funnel).
        trace_funnel_index      : natural                       := 0;
        -- Índice da janela do destino de trace nos pinos (com DBG_TRACE_SINK = PIB).
        trace_pib_index         : natural                       := 0;
        -- Índice da janela da ponte ATB (com DBG_TRACE_SINK = ATB).
        trace_atb_index         : natural                       := 0;
        -- Endereço do tratador da interrupção não mascarável do núcleo (ISA_SMRNMI), alinhado a 4 bytes.
        nmi_vector              : word_st                       := std_logic_vector(to_unsigned(4, XLEN));
        -- Endereço do tratador das exceções tomadas com mnstatus.NMIE em '0' (ISA_SMRNMI), alinhado a 4 bytes.
        nmi_exc_vector          : word_st                       := std_logic_vector(to_unsigned(8, XLEN))
    );
    port (
        -- Relógio do núcleo e das memórias de dados (estágios ID, EX e MEM).
        i_clk_core          : in    std_logic;
        -- Relógio das memórias de instrução (estágio IF), em fase com o do núcleo.
        i_clk_fetch         : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst               : in    std_logic                     := '0';
        -- Interrupção não mascarável do núcleo (Smrnmi), de nível e sem relação com os clocks; o SoC a sincroniza.
        i_nmi               : in    std_logic                     := '0';
        -- JTAG da depuração (DBG_JTAG = PINS): clock de teste.
        i_jtag_tck          : in    std_logic                     := '0';
        -- JTAG da depuração: seleção de modo de teste.
        i_jtag_tms          : in    std_logic                     := '1';
        -- JTAG da depuração: dado serial de entrada.
        i_jtag_tdi          : in    std_logic                     := '0';
        -- JTAG da depuração: reset de teste, ativo em '0'; sem o pino, fica em '1'.
        i_jtag_trst_n       : in    std_logic                     := '1';
        -- JTAG da depuração: dado serial de saída.
        o_jtag_tdo          : out   std_logic;
        -- Virtual JTAG da depuração (DBG_JTAG = VIRTUAL), que o topo instancia: clock da cadeia.
        i_debug_tck         : in    std_logic                     := '0';
        -- Virtual JTAG da depuração: dado vindo do hospedeiro.
        i_debug_tdi         : in    std_logic                     := '0';
        -- Virtual JTAG da depuração: dado para o hospedeiro.
        o_debug_tdo         : out   std_logic;
        -- Virtual JTAG da depuração: registrador de instrução, o do DTM.
        i_debug_ir_in       : in    std_logic_vector(4 downto 0)  := "00000";
        -- Virtual JTAG da depuração: estado Capture-DR.
        i_debug_state_cdr   : in    std_logic                     := '0';
        -- Virtual JTAG da depuração: estado Shift-DR.
        i_debug_state_sdr   : in    std_logic                     := '0';
        -- Virtual JTAG da depuração: estado Update-DR.
        i_debug_state_udr   : in    std_logic                     := '0';
        -- Trace nos pinos (DBG_TRACE_SINK = PIB): relógio de trace.
        o_trc_clk           : out   std_logic;
        -- Trace nos pinos: dados; um bit só no modo serial.
        o_trc_data          : out   std_logic_vector(maximum(DBG_TRACE_PIB_WIDTH, 1) - 1 downto 0);
        -- Ponte ATB (DBG_TRACE_SINK = ATB): ATVALID.
        o_atvalid           : out   std_logic;
        -- Ponte ATB: ATREADY.
        i_atready           : in    std_logic                     := '1';
        -- Ponte ATB: ATDATA.
        o_atdata            : out   std_logic_vector(31 downto 0);
        -- Ponte ATB: ATBYTES, bytes válidos menos um.
        o_atbytes           : out   std_logic_vector(1 downto 0);
        -- Ponte ATB: ATID.
        o_atid              : out   std_logic_vector(6 downto 0);
        -- Ponte ATB: AFVALID, pedido de esvaziamento.
        i_afvalid           : in    std_logic                     := '0';
        -- Ponte ATB: AFREADY, esvaziamento concluído.
        o_afready           : out   std_logic;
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

    -- O papel de E/S existe: pedido pelo generic e com largura maior que zero.
    constant SWITCHES_PRESENT  : boolean := soc_switches and switches_width > 0;
    -- O papel dos botões existe: pedido pelo generic e com largura maior que zero.
    constant KEYS_PRESENT      : boolean := soc_keys and keys_width > 0;
    -- O papel do display existe: pedido pelo generic e com pelo menos um dígito.
    constant DISPLAY_PRESENT   : boolean := soc_display and display_digits > 0;

    -- Componentes de trace que a plataforma tem, cada um com a sua janela.
    constant TRACE_RAM_PRESENT    : boolean := DBG_TRACE and DBG_TRACE_SINK = RAM;
    -- Há um funil de trace.
    constant TRACE_FUNNEL_PRESENT : boolean := DBG_TRACE and soc_trace_funnel;
    -- Há o destino nos pinos.
    constant TRACE_PIB_PRESENT    : boolean := DBG_TRACE and DBG_TRACE_SINK = PIB;
    -- Há a ponte ATB.
    constant TRACE_ATB_PRESENT    : boolean := DBG_TRACE and DBG_TRACE_SINK = ATB;

    -- Número de temporizadores de uso geral: os elementos de timer_indices, ou zero com o valor padrão NO_INTEGERS.
    constant TIMER_N : natural := count_of(timer_indices);
    -- Número de fontes do PLIC dos temporizadores: os elementos de timer_irq_ids, ou zero com o valor padrão.
    constant TIMER_IRQ_N : natural := count_of(timer_irq_ids);

    -- Janela, em KiB, do chip da FLASH nos roteadores dos dados e da busca, que as asserções conferem.
    constant D_INSTR_WINDOW_KIB : natural := data_instr_window_kib(MEM_L1D, BOOT_KIB, instr_end_kib);
    -- Janela, em KiB, do chip da FLASH no roteador da busca.
    constant I_INSTR_WINDOW_KIB : natural := fetch_instr_window_kib(instr_end_kib);

    -- Primeiro KiB da memória de instruções, do config_pkg: ela pode começar bem acima da BOOT_MEMORY.
    constant INSTR_FIRST_KIB : natural := to_integer(shift_right(work.config_pkg.INSTR_BASE, 10));

    -- Periféricos de instância única: se existem, a janela e a fonte do PLIC de cada um. O CLINT, o PLIC e os
    -- componentes de trace não são fontes do PLIC.
    constant SINGLE_PERIPHERALS : soc_periph_table_t(0 to 12) := (
        (PRIV_M_INTERRUPTS, clint_index, 0),
        (PRIV_M_INTERRUPTS, plic_index, 0),
        (SWITCHES_PRESENT, switches_index, switches_irq_id),
        (KEYS_PRESENT, keys_index, keys_irq_id),
        (DISPLAY_PRESENT, display_index, 0),
        (soc_uart_jtag, uart_jtag_index, uart_jtag_irq_id),
        (soc_uart_pins, uart_pins_index, uart_pins_irq_id),
        (soc_flash_ctrl, flash_ctrl_index, flash_ctrl_irq_id),
        (DBG_TRACE, trace_te_index, 0),
        (TRACE_RAM_PRESENT, trace_ram_index, 0),
        (TRACE_FUNNEL_PRESENT, trace_funnel_index, 0),
        (TRACE_PIB_PRESENT, trace_pib_index, 0),
        (TRACE_ATB_PRESENT, trace_atb_index, 0)
    );
    -- A tabela de periféricos inteira: os de instância única, os temporizadores e os externos.
    constant PERIPHERAL_TABLE : soc_periph_table_t := soc_periph_table(
        SINGLE_PERIPHERALS, timer_indices, timer_irq_ids, ext_indices, ext_irq_ids
    );
    -- Primeira linha dos periféricos externos na tabela.
    constant EXT_FIRST : natural := SINGLE_PERIPHERALS'length + TIMER_N;

    -- Há algum periférico na janela de periféricos.
    constant SOC_PERIPHERALS : boolean := any_present(PERIPHERAL_TABLE);

    -- Tamanho máximo, em KiB, de uma região que a janela das caches cobre.
    constant CACHE_WINDOW_KIB : natural := 2 ** (cache_window_bits - 10);

    -- Reset do sistema: o do topo ou o ndmreset do Debug Module.
    signal rst          : std_logic;
    -- ndmreset do Debug Module.
    signal ndmreset     : std_logic;
    -- Pedidos do Debug Module ao hart.
    signal dbg_req      : soc_dbg_req_t;
    -- Respostas do hart ao Debug Module.
    signal dbg_rsp      : soc_dbg_rsp_t;
    -- RHTI de instruções do hart.
    signal rhti         : rhti_instr_t;
    -- RHTI de dados do hart.
    signal rhti_data    : rhti_data_t;
    -- Parada pedida pelo codificador de trace.
    signal trace_stall  : std_logic;
    -- Palavras lidas dos componentes de trace.
    signal trace_rdata  : soc_trace_rdata_t;

    -- Janela de periféricos, do hart para as interrupções e os periféricos.
    signal periph       : soc_periph_req_t;
    -- Janela de periféricos: pulso de escrita, um bit por periférico.
    signal periph_we    : std_logic_vector(periph_count - 1 downto 0);
    -- Janela de periféricos: pulso de leitura, um bit por periférico.
    signal periph_re    : std_logic_vector(periph_count - 1 downto 0);
    -- Janela de periféricos: dados lidos, 32 bits por periférico.
    signal periph_rdata : std_logic_vector(periph_count * XLEN - 1 downto 0);
    -- Palavra lida da janela do CLINT.
    signal clint_rdata  : word_st;
    -- Palavra lida da janela do PLIC.
    signal plic_rdata   : word_st;
    -- Linhas de interrupção dos periféricos para o PLIC.
    signal irq_lines    : std_logic_vector(plic_n_sources downto 1);
    -- Interrupções de máquina e mtime, do CLINT e do PLIC para o hart.
    signal irq          : soc_irq_t;
    -- Interrupção não mascarável sincronizada no clock do núcleo.
    signal nmi_sync     : std_logic_vector(0 downto 0);

    -- Busca de instrução do hart para a ponte de busca, e a resposta.
    signal fetch_req : soc_fetch_req_t;
    -- Resposta da ponte de busca.
    signal fetch_rsp : soc_fetch_rsp_t;
    -- Lado da memória da cache de instruções.
    signal instr_req : soc_mem_req_t;
    -- Resposta à cache de instruções.
    signal instr_rsp : soc_mem_rsp_t;
    -- Lado da memória dos dados.
    signal data_req  : soc_mem_req_t;
    -- Resposta aos dados.
    signal data_rsp  : soc_mem_rsp_t;
    -- Face do chip de instruções.
    signal imem_req   : soc_mem_req_t;
    -- Resposta do chip de instruções.
    signal imem_rsp   : soc_mem_rsp_t;
    -- Face do chip de RAM, porta de dados.
    signal dmemd_req  : soc_mem_req_t;
    -- Resposta do chip de RAM, porta de dados.
    signal dmemd_rsp  : soc_mem_rsp_t;
    -- Face do chip de RAM, porta de instruções.
    signal dmemi_req  : soc_mem_req_t;
    -- Resposta do chip de RAM, porta de instruções.
    signal dmemi_rsp  : soc_mem_rsp_t;

begin

    rst <= i_rst or ndmreset;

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
    assert instr_end_kib >= BOOT_KIB
        report "instr_end_kib deve ser no mínimo o tamanho da BOOT_MEMORY em KiB, "
               & "a memória de instruções começa logo depois dela"
        severity failure;
    assert data_base_kib >= instr_end_kib
        report "data_base_kib deve ser no mínimo instr_end_kib, os dados não podem sobrepor as instruções"
        severity failure;
    assert data_end_kib > data_base_kib
        report "data_end_kib deve ser maior que data_base_kib, a memória de dados precisa de ao menos 1 KiB"
        severity failure;
    -- A janela do chip da FLASH nos roteadores cobre as instruções inteiras, senão a leitura acima dela devolveria
    -- zero.
    assert (not instr_on_bus) or
        (D_INSTR_WINDOW_KIB >= instr_end_kib - INSTR_FIRST_KIB and I_INSTR_WINDOW_KIB >= instr_end_kib - INSTR_FIRST_KIB)
        report "a janela dos roteadores não cobre a memória de instruções inteira"
        severity failure;

    -- O núcleo lê o mapa do config_pkg da plataforma, e os genéricos do SoC (que o topo lê do pacote do mapa)
    -- têm de concordar com ele, senão o roteamento do SoC e a decodificação do núcleo divergem.
    assert is_kib_address(work.config_pkg.INSTR_END, instr_end_kib)
        report "instr_end_kib difere de INSTR_END do config_pkg"
        severity failure;
    assert is_kib_address(work.config_pkg.DATA_BASE, data_base_kib)
        report "data_base_kib difere de DATA_BASE do config_pkg"
        severity failure;
    assert is_kib_address(work.config_pkg.DATA_END, data_end_kib)
        report "data_end_kib difere de DATA_END do config_pkg"
        severity failure;
    assert log2_exact(boot_memory_size_bytes) = work.config_pkg.BOOT_MEMORY_BITS
        report "boot_memory_size_bytes difere de BOOT_MEMORY_BITS do config_pkg"
        severity failure;
    assert instr_on_bus = work.config_pkg.MEM_INSTR_ON_BUS and data_on_bus = work.config_pkg.MEM_DATA_ON_BUS
        report "instr_on_bus e data_on_bus diferem de MEM_INSTR_ON_BUS e MEM_DATA_ON_BUS do config_pkg"
        severity failure;
    -- A cache de instruções exige as instruções no barramento e a de dados, os dados (a regra estrita do config_pkg).
    assert (not mem_l1i) or instr_on_bus
        report "mem_l1i exige instr_on_bus, a cache de instruções só existe do lado do barramento"
        severity failure;
    assert (not work.config_pkg.MEM_L1I) or mem_l1i
        report "o config_pkg tem MEM_L1I, e o SoC não instancia a cache de instruções"
        severity failure;
    assert (not MEM_L1D) or data_on_bus
        report "MEM_L1D exige data_on_bus, a cache de dados só existe do lado do barramento"
        severity failure;
    -- As regiões alcançadas pelas caches ou pela ponte de busca cabem na janela de
    -- 2**cache_window_bits bytes. O que conta é o tamanho da região, não o endereço dela: a tag e o alias guardam os
    -- bits baixos, que não se repetem dentro de uma janela.
    assert (not instr_on_bus) or instr_end_kib <= INSTR_FIRST_KIB + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de instruções (da base dela a instr_end_kib) não cabe na janela da busca de instruções"
        severity failure;
    assert (not (instr_on_bus and MEM_L1D)) or instr_end_kib <= INSTR_FIRST_KIB + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de instruções (da base dela a instr_end_kib) não cabe na janela da cache de dados"
        severity failure;
    assert (not (data_on_bus and MEM_L1D)) or data_end_kib <= data_base_kib + CACHE_WINDOW_KIB
        report "cache_window_bits pequeno demais, "
               & "a memória de dados (data_base_kib até data_end_kib) não cabe na janela da cache de dados"
        severity failure;

    -- A tabela de janelas é a do interconector: alinhada, de máscara contígua e sem sobreposição, e o índice de
    -- cada periférico presente cai nela e é só dele.
    assert windows_valid(periph_bases, periph_masks) and periph_bases'length = periph_count
        report "periph_bases e periph_masks: tabela de janelas inválida (janela desalinhada, máscara não contígua, "
               & "sobreposição ou tamanho diferente de periph_count)"
        severity failure;

    -- Cada cache tem ao menos duas linhas de 128 bits e tamanho em potência de dois.
    assert (not mem_l1i) or (mem_l1i_size_bits >= 256 and is_power_of_two(mem_l1i_size_bits))
        report "mem_l1i_size_bits deve ser potência de dois de pelo menos 256 bits com mem_l1i"
        severity failure;
    assert (not MEM_L1D) or (mem_l1d_size_bits >= 256 and is_power_of_two(mem_l1d_size_bits))
        report "mem_l1d_size_bits deve ser potência de dois de pelo menos 256 bits com MEM_L1D"
        severity failure;

    -- Opções que só existem dentro de uma cache não valem sem ela.
    assert MEM_L1D or (not mem_l1d_bypass)
        report "mem_l1d_bypass exige MEM_L1D, a página de desvio só existe na cache de dados"
        severity failure;
    -- Sem a cache, early_fetch_addr só muda o endereço que a BOOT_MEMORY lê: a ponte de busca segue no PC atual.
    assert fast_mem_l1i_select or (not (mem_l1i and early_fetch_addr))
        report "early_fetch_addr exige fast_mem_l1i_select, a seleção da cache sai do endereço registrado"
        severity failure;
    assert mem_l1i or (not fast_mem_l1i_select)
        report "fast_mem_l1i_select exige mem_l1i, "
               & "a seleção pelo endereço registrado só existe na cache de instruções"
        severity failure;

    -- A polaridade dos pinos da UART só tem efeito no papel de pinos.
    assert soc_uart_pins or (not (uart_tx_invert or uart_rx_invert))
        report "uart_tx_invert e uart_rx_invert exigem soc_uart_pins, "
               & "a polaridade só vale para os pinos TX e RX"
        severity failure;

    assert DBG_TRACE or not soc_trace_funnel
        report "soc_trace_funnel exige DBG_TRACE, o funil leva o fluxo do codificador"
        severity failure;

    assert table_indices_valid(PERIPHERAL_TABLE, 0, SINGLE_PERIPHERALS'length - 1, periph_count)
        report "clint_index, plic_index, switches_index, keys_index, display_index, uart_jtag_index, "
               & "uart_pins_index, flash_ctrl_index e os trace_*_index: um periférico presente fica fora da tabela "
               & "ou dois usam o mesmo índice"
        severity failure;
    assert table_lines_valid(PERIPHERAL_TABLE, 0, SINGLE_PERIPHERALS'length - 1, plic_n_sources)
        report "switches_irq_id, keys_irq_id, uart_jtag_irq_id, uart_pins_irq_id e flash_ctrl_irq_id: uma fonte "
               & "passa de plic_n_sources ou dois periféricos presentes usam a mesma"
        severity failure;

    -- Um temporizador por elemento de timer_indices, cada um com a sua linha do PLIC.
    assert TIMER_IRQ_N = TIMER_N
        report "timer_indices e timer_irq_ids têm tamanhos diferentes: cada temporizador tem uma fonte do PLIC"
        severity failure;
    assert table_indices_valid(PERIPHERAL_TABLE, SINGLE_PERIPHERALS'length, EXT_FIRST - 1, periph_count)
        report "timer_indices: um temporizador fica fora da tabela de periféricos ou usa o índice de outro periférico"
        severity failure;
    assert table_lines_valid(PERIPHERAL_TABLE, SINGLE_PERIPHERALS'length, EXT_FIRST - 1, plic_n_sources)
        report "timer_irq_ids: uma fonte passa de plic_n_sources, é a de outro periférico presente ou se repete"
        severity failure;

    -- Um periférico externo por elemento de ext_indices, cada um com a sua fonte do PLIC.
    assert count_of(ext_irq_ids) = count_of(ext_indices)
        report "ext_indices e ext_irq_ids têm tamanhos diferentes: cada periférico externo tem uma fonte do PLIC"
        severity failure;
    assert ext_addr_width <= plic_addr_width
        report "ext_addr_width passa da largura do endereço da janela de periféricos"
        severity failure;
    assert table_indices_valid(PERIPHERAL_TABLE, EXT_FIRST, PERIPHERAL_TABLE'high, periph_count)
        report "ext_indices: um periférico externo fica fora da tabela de periféricos ou repete o índice de outro"
        severity failure;
    assert table_lines_valid(PERIPHERAL_TABLE, EXT_FIRST, PERIPHERAL_TABLE'high, plic_n_sources)
        report "ext_irq_ids: uma fonte passa de plic_n_sources, é a de outro periférico presente ou se repete"
        severity failure;

    -- As faces dos chips: cada porta do SoC num campo do pedido ou da resposta.
    imem_rsp.ready   <= i_imem_ready;
    imem_rsp.rdata   <= i_imem_rdata;
    imem_rsp.rdata_x <= i_imem_rdata_x;
    dmemd_rsp.ready    <= i_dmemd_ready;
    dmemd_rsp.rdata    <= i_dmemd_rdata;
    dmemd_rsp.rdata_x  <= i_dmemd_rdata_x;
    dmemi_rsp.ready    <= i_dmemi_ready;
    dmemi_rsp.rdata    <= i_dmemi_rdata;
    dmemi_rsp.rdata_x  <= i_dmemi_rdata_x;

    o_imem_addr     <= imem_req.addr;
    o_imem_rden     <= imem_req.rden;
    o_imem_line     <= imem_req.line;
    o_imem_advance  <= imem_req.advance;
    o_dmemd_addr    <= dmemd_req.addr;
    o_dmemd_wdata   <= dmemd_req.wdata;
    o_dmemd_byteena <= dmemd_req.byteena;
    o_dmemd_rden    <= dmemd_req.rden;
    o_dmemd_wren    <= dmemd_req.wren;
    o_dmemd_line    <= dmemd_req.line;
    o_dmemd_advance <= dmemd_req.advance;
    o_dmemd_wdata_x <= dmemd_req.wdata_x;
    o_dmemi_addr    <= dmemi_req.addr;
    o_dmemi_rden    <= dmemi_req.rden;
    o_dmemi_line    <= dmemi_req.line;
    o_dmemi_advance <= dmemi_req.advance;

    inst_nmi_sync : entity work.synchronizer
        port map (
            i_clk  => i_clk_core,
            i_rst  => rst,
            i_d(0) => i_nmi,
            o_d    => nmi_sync
        );

    inst_tile : entity work.soc_tile
        generic map (
            instr_on_bus            => instr_on_bus,
            data_on_bus             => data_on_bus,
            any_peripheral          => SOC_PERIPHERALS,
            boot_kib                => BOOT_KIB,
            instr_end_kib             => instr_end_kib,
            periph_count            => periph_count,
            periph_bases            => periph_bases,
            periph_masks            => periph_masks,
            strict_periph           => strict_periph,
            periph_addr_width       => plic_addr_width,
            mem_l1i                 => mem_l1i,
            mem_l1i_size_bits       => mem_l1i_size_bits,
            mem_l1d_size_bits       => mem_l1d_size_bits,
            mem_l1d_write_buffer    => mem_l1d_write_buffer,
            mem_l1d_scratch_kib     => mem_l1d_scratch_kib,
            mem_l1d_scratch_base_kib => mem_l1d_scratch_base_kib,
            mem_l1d_hit_latency     => mem_l1d_hit_latency,
            cache_window_bits       => cache_window_bits,
            hpm_counters            => hpm_counters,
            hpm_width               => hpm_width,
            fast_mem_l1i_select     => fast_mem_l1i_select,
            early_fetch_addr        => early_fetch_addr,
            mem_l1d_bypass          => mem_l1d_bypass,
            mem_l1d_bypass_page     => mem_l1d_bypass_page,
            nmi_vector              => nmi_vector,
            nmi_exc_vector          => nmi_exc_vector
        )
        port map (
            i_nmi          => nmi_sync(0),
            i_clk_core     => i_clk_core,
            i_clk_fetch    => i_clk_fetch,
            i_rst          => rst,
            o_retire       => o_retire,
            o_if_addr      => o_if_addr,
            o_if_rden      => o_if_rden,
            i_boot_data    => i_boot_data,
            i_imem_data    => i_imem_data,
            o_imem_addr2   => o_imem_addr2,
            o_imem_rden2   => o_imem_rden2,
            i_imem_data2   => i_imem_data2,
            o_dmem_en      => o_dmem_en,
            o_dmem_wren    => o_dmem_wren,
            o_dmem_rden    => o_dmem_rden,
            o_dmem_addr    => o_dmem_addr,
            o_dmem_wdata   => o_dmem_wdata,
            o_dmem_byteena => o_dmem_byteena,
            i_dmem_rdata   => i_dmem_rdata,
            i_irq          => irq,
            o_periph       => periph,
            o_periph_we    => periph_we,
            o_periph_re    => periph_re,
            i_periph_rdata => periph_rdata,
            o_fetch_req    => fetch_req,
            i_fetch_rsp    => fetch_rsp,
            o_instr_req    => instr_req,
            i_instr_rsp    => instr_rsp,
            o_data_req     => data_req,
            i_data_rsp     => data_rsp,
            i_imem_busy    => i_imem_busy,
            i_inval_valid  => i_inval_valid,
            i_inval_first  => i_inval_first,
            i_inval_last   => i_inval_last,
            i_dbg          => dbg_req,
            o_dbg          => dbg_rsp,
            o_rhti         => rhti,
            o_rhti_data    => rhti_data,
            i_trace_stall  => trace_stall
        );

    inst_debug : entity work.soc_debug
        port map (
            i_clk      => i_clk_core,
            i_rst      => i_rst,
            i_tck      => i_jtag_tck,
            i_tms      => i_jtag_tms,
            i_tdi      => i_jtag_tdi,
            i_trst_n   => i_jtag_trst_n,
            o_tdo      => o_jtag_tdo,
            i_vjtag_tck => i_debug_tck,
            i_vjtag_tdi => i_debug_tdi,
            o_vjtag_tdo => o_debug_tdo,
            i_vjtag_ir  => i_debug_ir_in,
            i_vjtag_cdr => i_debug_state_cdr,
            i_vjtag_sdr => i_debug_state_sdr,
            i_vjtag_udr => i_debug_state_udr,
            o_dbg      => dbg_req,
            i_dbg      => dbg_rsp,
            o_ndmreset => ndmreset
        );

    inst_trace : entity work.soc_trace
        generic map (
            periph_count => periph_count,
            te_index     => trace_te_index,
            ram_index    => trace_ram_index,
            soc_funnel   => TRACE_FUNNEL_PRESENT,
            funnel_index => trace_funnel_index,
            pib_index    => trace_pib_index,
            atb_index    => trace_atb_index
        )
        port map (
            i_clk       => i_clk_core,
            i_rst       => rst,
            i_rhti      => rhti,
            i_rhti_data => rhti_data,
            o_stall     => trace_stall,
            i_periph    => periph,
            i_periph_we => periph_we,
            i_periph_re => periph_re,
            o_rdata     => trace_rdata,
            o_trc_clk   => o_trc_clk,
            o_trc_data  => o_trc_data,
            o_atvalid   => o_atvalid,
            i_atready   => i_atready,
            o_atdata    => o_atdata,
            o_atbytes   => o_atbytes,
            o_atid      => o_atid,
            i_afvalid   => i_afvalid,
            o_afready   => o_afready
        );

    inst_memory : entity work.soc_memory
        generic map (
            instr_on_bus      => instr_on_bus,
            data_on_bus       => data_on_bus,
            mem_l1i           => mem_l1i,
            boot_kib          => BOOT_KIB,
            instr_end_kib       => instr_end_kib,
            cache_window_bits => cache_window_bits
        )
        port map (
            i_clk       => i_clk_core,
            i_rst       => rst,
            i_fetch_req => fetch_req,
            o_fetch_rsp => fetch_rsp,
            i_instr_req => instr_req,
            o_instr_rsp => instr_rsp,
            i_data_req  => data_req,
            o_data_rsp  => data_rsp,
            o_imem_req  => imem_req,
            i_imem_rsp  => imem_rsp,
            o_dmemd_req  => dmemd_req,
            i_dmemd_rsp  => dmemd_rsp,
            o_dmemi_req  => dmemi_req,
            i_dmemi_rsp  => dmemi_rsp
        );

    inst_interrupts : entity work.soc_interrupts
        generic map (
            periph_count       => periph_count,
            clint_tick_cycles  => clint_tick_cycles,
            clint_index        => clint_index,
            plic_index         => plic_index,
            plic_n_sources     => plic_n_sources,
            plic_priority_bits => plic_priority_bits,
            plic_addr_width    => plic_addr_width,
            registered_irqs    => registered_irqs
        )
        port map (
            i_clk         => i_clk_core,
            i_rst         => rst,
            i_periph      => periph,
            i_periph_we   => periph_we,
            i_periph_re   => periph_re,
            o_clint_rdata => clint_rdata,
            o_plic_rdata  => plic_rdata,
            i_sources     => irq_lines,
            o_irq         => irq
        );

    inst_peripherals : entity work.soc_peripherals
        generic map (
            periph_count        => periph_count,
            clint_index         => clint_index,
            plic_index          => plic_index,
            plic_n_sources      => plic_n_sources,
            soc_flash_ctrl      => soc_flash_ctrl,
            flash_ctrl_index    => flash_ctrl_index,
            timer_indices       => timer_indices,
            timer_irq_ids       => timer_irq_ids,
            ext_indices         => ext_indices,
            ext_irq_ids         => ext_irq_ids,
            ext_addr_width      => ext_addr_width,
            soc_switches        => SWITCHES_PRESENT,
            switches_index      => switches_index,
            switches_width      => switches_width,
            switches_active_low => switches_active_low,
            soc_keys            => KEYS_PRESENT,
            keys_index          => keys_index,
            keys_width          => keys_width,
            keys_active_low     => keys_active_low,
            soc_display         => DISPLAY_PRESENT,
            display_index       => display_index,
            display_digits      => display_digits,
            display_active_low  => display_active_low,
            soc_uart_jtag       => soc_uart_jtag,
            uart_jtag_index     => uart_jtag_index,
            soc_uart_pins       => soc_uart_pins,
            uart_pins_index     => uart_pins_index,
            uart_tx_invert      => uart_tx_invert,
            uart_rx_invert      => uart_rx_invert,
            uart_pins_irq_id    => uart_pins_irq_id,
            uart_jtag_irq_id    => uart_jtag_irq_id,
            switches_irq_id     => switches_irq_id,
            keys_irq_id         => keys_irq_id,
            flash_ctrl_irq_id   => flash_ctrl_irq_id,
            trace_encoder       => DBG_TRACE,
            trace_te_index      => trace_te_index,
            trace_ram           => TRACE_RAM_PRESENT,
            trace_ram_index     => trace_ram_index,
            trace_funnel        => TRACE_FUNNEL_PRESENT,
            trace_funnel_index  => trace_funnel_index,
            trace_pib           => TRACE_PIB_PRESENT,
            trace_pib_index     => trace_pib_index,
            trace_atb           => TRACE_ATB_PRESENT,
            trace_atb_index     => trace_atb_index
        )
        port map (
            i_clk               => i_clk_core,
            i_rst               => rst,
            i_periph            => periph,
            i_periph_we         => periph_we,
            i_periph_re         => periph_re,
            o_periph_rdata      => periph_rdata,
            i_clint_rdata       => clint_rdata,
            i_plic_rdata        => plic_rdata,
            i_trace_rdata       => trace_rdata,
            o_irq_lines         => irq_lines,
            io_switches         => io_switches,
            io_keys             => io_keys,
            o_display_hex       => o_display_hex,
            o_display_value     => o_display_value,
            i_display_tck       => i_display_tck,
            i_display_tdi       => i_display_tdi,
            o_display_tdo       => o_display_tdo,
            i_display_ir_in     => i_display_ir_in,
            i_display_state_cdr => i_display_state_cdr,
            i_display_state_sdr => i_display_state_sdr,
            i_display_state_udr => i_display_state_udr,
            i_display_state_uir => i_display_state_uir,
            o_display_fail      => o_display_fail,
            i_uart_tck          => i_uart_tck,
            i_uart_tdi          => i_uart_tdi,
            o_uart_tdo          => o_uart_tdo,
            i_uart_ir_in        => i_uart_ir_in,
            i_uart_state_cdr    => i_uart_state_cdr,
            i_uart_state_sdr    => i_uart_state_sdr,
            i_uart_state_udr    => i_uart_state_udr,
            i_uart_state_uir    => i_uart_state_uir,
            i_uart_rx           => i_uart_rx,
            o_uart_tx           => o_uart_tx,
            o_flash_cmd_valid   => o_flash_cmd_valid,
            o_flash_cmd_op      => o_flash_cmd_op,
            o_flash_cmd_addr    => o_flash_cmd_addr,
            i_flash_cmd_busy    => i_flash_cmd_busy,
            i_flash_cmd_wel     => i_flash_cmd_wel,
            i_flash_cmd_refused => i_flash_cmd_refused,
            i_flash_buf_idx     => i_flash_buf_idx,
            o_flash_buf_data    => o_flash_buf_data,
            o_ext_addr          => o_ext_addr,
            o_ext_wdata         => o_ext_wdata,
            o_ext_byteena       => o_ext_byteena,
            o_ext_we            => o_ext_we,
            o_ext_re            => o_ext_re,
            i_ext_rdata         => i_ext_rdata,
            i_ext_irq           => i_ext_irq
        );

end architecture behaviour;
