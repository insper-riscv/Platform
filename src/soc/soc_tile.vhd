-- =============================================================================
-- Bloco de um hart: núcleo, interconexão de dados, L1I e L1D
--
-- É o bloco que se repete por hart. A interconexão fica aqui porque é o caminho do núcleo
-- até a cache de dados: ela separa a janela de periféricos, que sai por o_periph_*, do
-- pedido às memórias, que passa pela L1D (ou direto, sem ela) e sai por o_data_req. As
-- instruções no barramento saem por o_instr_req com a L1I, ou por o_fetch_req para a
-- ponte de busca do soc_memory, sem ela. As memórias diretas do núcleo saem como portas.
--
--   instr_on_bus = instruções no barramento (MEM_INSTR_ON_BUS do config_pkg)
--   data_on_bus = dados no barramento (MEM_DATA_ON_BUS do config_pkg)
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.rhti_pkg.all;
use work.interconnect_pkg.all;
use work.soc_pkg.all;

entity soc_tile is
    generic (
        -- A memória de instruções é alcançada pelo barramento.
        instr_on_bus            : boolean;
        -- A memória de dados é alcançada pelo barramento.
        data_on_bus             : boolean;
        -- Há algum periférico na janela de periféricos.
        any_peripheral          : boolean;
        -- Tamanho da BOOT_MEMORY em KiB, onde a memória de instruções começa.
        boot_kib                : natural;
        -- Fim exclusivo, em KiB, da memória de instruções.
        instr_end_kib             : natural;
        -- Número de janelas da tabela de periféricos.
        periph_count            : natural;
        -- Base de cada janela de periférico.
        periph_bases            : addr_array_t;
        -- Máscara de cada janela de periférico.
        periph_masks            : addr_array_t;
        -- O padding de uma janela de periférico termina em erro.
        strict_periph           : boolean;
        -- Largura do endereço de palavra da janela de periféricos (a do PLIC).
        periph_addr_width       : positive range 1 to SOC_PERIPH_ADDR_MAX;
        -- Existe cache de instruções.
        mem_l1i                 : boolean;
        -- Tamanho da cache de instruções em bits.
        mem_l1i_size_bits       : positive;
        -- Tamanho da cache de dados em bits.
        mem_l1d_size_bits       : positive;
        -- Palavras da fila de escrita da cache de dados.
        mem_l1d_write_buffer    : natural;
        -- Tamanho em KiB da memória interna da cache de dados.
        mem_l1d_scratch_kib     : natural range 0 to 256;
        -- Base em KiB da memória interna da cache de dados.
        mem_l1d_scratch_base_kib : natural;
        -- Clocks de um acerto da cache de dados.
        mem_l1d_hit_latency     : natural range 1 to 2;
        -- Largura da janela de endereços das caches, em bits.
        cache_window_bits       : natural range 12 to 29;
        -- Quantidade de contadores de eventos do Zihpm.
        hpm_counters         : natural range 0 to 29;
        -- Largura, em bits, de cada contador de eventos do Zihpm.
        hpm_width            : natural range 0 to 64;
        -- A cache de instruções escolhe a região pelo endereço registrado.
        fast_mem_l1i_select     : boolean;
        -- As memórias de instrução leem o endereço do PC do ciclo seguinte.
        early_fetch_addr        : boolean;
        -- Uma página da memória de dados nunca é guardada na cache de dados.
        mem_l1d_bypass          : boolean;
        -- Essa página, bits ADDR_BITS-1:12 do endereço.
        mem_l1d_bypass_page     : std_logic_vector(ADDR_BITS - 13 downto 0);
        -- Endereço do tratador da interrupção não mascarável do núcleo (ISA_SMRNMI), alinhado a 4 bytes.
        nmi_vector              : word_st                       := std_logic_vector(to_unsigned(4, XLEN));
        -- Endereço do tratador das exceções tomadas com mnstatus.NMIE em '0' (ISA_SMRNMI), alinhado a 4 bytes.
        nmi_exc_vector          : word_st                       := std_logic_vector(to_unsigned(8, XLEN))
    );
    port (
        -- Relógio do núcleo e das memórias de dados.
        i_clk_core     : in    std_logic;
        -- Relógio das memórias de instrução.
        i_clk_fetch    : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst          : in    std_logic;
        -- Pulso de retirada de instrução do núcleo.
        o_retire       : out   std_logic;
        -- Endereço de palavra da busca de instrução, para as memórias diretas.
        o_if_addr      : out   std_logic_vector(ADDR_BITS - 3 downto 0);
        -- Habilitação de leitura da busca de instrução.
        o_if_rden      : out   std_logic;
        -- Palavra de instrução lida da BOOT_MEMORY.
        i_boot_data    : in    word_st;
        -- Palavra de instrução lida da memória de instruções interna.
        i_imem_data    : in    word_st;
        -- Endereço de palavra da segunda porta da memória de instruções interna.
        o_imem_addr2   : out   std_logic_vector(ADDR_BITS - 3 downto 0);
        -- Habilitação de leitura da segunda porta da memória de instruções interna.
        o_imem_rden2   : out   std_logic;
        -- Palavra de dado lida da segunda porta da memória de instruções interna.
        i_imem_data2   : in    word_st;
        -- Habilita geral da memória de dados interna.
        o_dmem_en      : out   std_logic;
        -- Habilita de escrita da memória de dados interna.
        o_dmem_wren    : out   std_logic;
        -- Habilita de leitura da memória de dados interna.
        o_dmem_rden    : out   std_logic;
        -- Endereço de byte do acesso à memória de dados interna.
        o_dmem_addr    : out   addr_st;
        -- Dado de escrita da memória de dados interna.
        o_dmem_wdata   : out   word_st;
        -- Habilita de bytes da escrita na memória de dados interna.
        o_dmem_byteena : out   std_logic_vector(3 downto 0);
        -- Dado lido da memória de dados interna.
        i_dmem_rdata   : in    word_st;
        -- Interrupções de máquina e mtime.
        i_irq          : in    soc_irq_t;
        -- Pedidos do Debug Module ao hart.
        i_dbg          : in    soc_dbg_req_t := SOC_DBG_REQ_IDLE;
        -- Respostas do hart ao Debug Module.
        o_dbg          : out   soc_dbg_rsp_t;
        -- Interface de instruções da RHTI para o codificador de trace.
        o_rhti         : out   rhti_instr_t;
        -- Interface de dados da RHTI.
        o_rhti_data    : out   rhti_data_t;
        -- Parada pedida pelo codificador de trace.
        i_trace_stall  : in    std_logic := '0';
        -- Interrupção não mascarável do núcleo (Smrnmi), de nível, já no domínio de clock do núcleo.
        i_nmi          : in    std_logic := '0';
        -- Janela de periféricos: endereço, dado e habilitação de bytes.
        o_periph       : out   soc_periph_req_t;
        -- Janela de periféricos: pulso de escrita, um bit por periférico.
        o_periph_we    : out   std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: pulso de leitura, um bit por periférico.
        o_periph_re    : out   std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: dados lidos, 32 bits por periférico.
        i_periph_rdata : in    std_logic_vector(periph_count * XLEN - 1 downto 0);
        -- Busca de instrução para a ponte de busca.
        o_fetch_req    : out   soc_fetch_req_t;
        -- Resposta da ponte de busca.
        i_fetch_rsp    : in    soc_fetch_rsp_t;
        -- Lado da memória da cache de instruções.
        o_instr_req    : out   soc_mem_req_t;
        -- Resposta à cache de instruções.
        i_instr_rsp    : in    soc_mem_rsp_t;
        -- Lado da memória dos dados (da cache de dados, ou da interconexão sem ela).
        o_data_req     : out   soc_mem_req_t;
        -- Resposta aos dados.
        i_data_rsp     : in    soc_mem_rsp_t;
        -- Chip de instruções ocupado com um acesso, evento do Zihpm.
        i_imem_busy    : in    std_logic;
        -- Região da FLASH regravada: pulso que derruba as linhas das caches.
        i_inval_valid  : in    std_logic;
        -- Região da FLASH regravada: primeiro endereço de byte.
        i_inval_first  : in    addr_st;
        -- Região da FLASH regravada: último endereço de byte.
        i_inval_last   : in    addr_st
    );
end entity soc_tile;

architecture behaviour of soc_tile is

    -- Existe cache de dados no núcleo, do config_pkg.
    constant MEM_L1D : boolean := work.config_pkg.MEM_L1D;
    -- Interrupções de máquina, do config_pkg.
    constant PRIV_M_INTERRUPTS : boolean := work.config_pkg.PRIV_M_INTERRUPTS;

    -- Início, em KiB, da seleção pelo endereço registrado da cache de instruções; -1 usa a porta de seleção.
    function ic_select_from (fast : boolean; start_kib : natural) return integer is
    begin

        if fast then
            return start_kib;
        end if;

        return -1;

    end function ic_select_from;

    -- Primeiro endereço da memória de instruções, do config_pkg.
    constant INSTR_FIRST : addr_st := std_logic_vector(work.config_pkg.INSTR_BASE(ADDR_BITS - 1 downto 0));
    -- Último endereço da memória de instruções, do config_pkg.
    constant INSTR_LAST  : addr_st := std_logic_vector(resize(work.config_pkg.INSTR_END - 1, ADDR_BITS));
    -- Primeiro endereço da memória de dados, do config_pkg.
    constant DATA_FIRST  : addr_st := std_logic_vector(work.config_pkg.DATA_BASE(ADDR_BITS - 1 downto 0));
    -- Último endereço da memória de dados, do config_pkg.
    constant DATA_LAST   : addr_st := std_logic_vector(resize(work.config_pkg.DATA_END - 1, ADDR_BITS));

    -- Busca de instrução do núcleo.
    signal if_addr     : addr_st;
    -- Endereço de busca do PC do ciclo seguinte (o_if_addr_nx do núcleo).
    signal if_addr_nx  : addr_st;
    -- Endereço que as memórias de instrução leem: o do ciclo seguinte com early_fetch_addr, ou o PC atual.
    signal if_addr_mem : addr_st;
    -- Endereço da segunda porta das instruções (estágio MEM).
    signal imem_addr2  : addr_st;

    -- Endereço de dado em uma página que a cache de dados não guarda (mem_l1d_bypass).
    signal dc_bypass : std_logic := '0';

    -- Janela de periféricos como a interconexão a entrega.
    signal p_req : soc_periph_req_t                            := SOC_PERIPH_REQ_IDLE;
    -- Janela de periféricos: pulso de escrita, um bit por periférico.
    signal p_we  : std_logic_vector(periph_count - 1 downto 0) := (others => '0');
    -- Janela de periféricos: pulso de leitura, um bit por periférico.
    signal p_re  : std_logic_vector(periph_count - 1 downto 0) := (others => '0');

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
    -- Endereço efetivo do acesso que está em EX, que a cache de dados lê um ciclo antes do acesso
    -- (mem_l1d_hit_latency = 1).
    signal ex_ea_nx      : addr_st;
    -- Dado lido do barramento externo devolvido ao núcleo.
    signal sdram_rdata   : word_st   := (others => '0');
    -- Resposta do barramento externo pronta ('1' = pronta).
    signal sdram_ready   : std_logic := '1';
    -- Avanço do pipeline do núcleo liberado pela memória ('1' = avança).
    signal mem_advance   : std_logic;

    -- Sinais do núcleo: cache de instruções.
    signal ic_data  : word_st   := (others => '0');
    -- Cache de instruções pronta com a palavra pedida ('1' = pronta).
    signal ic_ready : std_logic := '1';
    -- Seleciona a cache de instruções para a região de instruções ('1' = selecionada).
    signal ic_sel   : std_logic;
    -- Invalidação da cache de instruções pelo FENCE.I ('1' = invalida).
    signal ic_inval : std_logic;
    -- Pedido de flush da cache de dados que o FENCE.I do núcleo faz antes de invalidar a cache de instruções.
    signal dc_flush : std_logic;

    -- O acesso externo do núcleo terminou sem escravo que o atenda: falha de acesso, junto com o ready.
    signal ext_error : std_logic;

    -- Pulso de falha (miss) na cache de instruções, evento do Zihpm.
    signal ic_miss        : std_logic := '0';
    -- Pulso de falha (miss) na cache de dados, evento do Zihpm.
    signal dc_miss        : std_logic := '0';
    -- Eventos externos do Zihpm: bit 0 falha de instrução, bit 1 falha de dados, bit 2 chip de instruções ocupado.
    signal hpm_ext_events : std_logic_vector(2 downto 0);

    -- Interconexão do núcleo para a cache de dados: endereço de byte do acesso.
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
    -- Cache de dados, lado da memória: o pedido.
    signal dd_req    : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Cache de dados concluiu o acesso pendente ('1' = concluído).
    signal dc_done   : std_logic;
    -- Cache de dados ocupada com um acesso ao chip ('1' = ocupada).
    signal dc_busy   : std_logic;

    -- Cache de instruções, lado da memória: o pedido.
    signal id_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;

begin

    if_addr_mem  <= if_addr_nx when early_fetch_addr else if_addr;
    o_if_addr    <= if_addr_mem(ADDR_BITS - 1 downto 2);
    o_imem_addr2 <= imem_addr2(ADDR_BITS - 1 downto 2);

    o_fetch_req.addr  <= if_addr;
    o_fetch_req.sel   <= ic_sel;
    o_fetch_req.inval <= ic_inval;

    o_periph    <= p_req;
    o_periph_we <= p_we;
    o_periph_re <= p_re;
    o_data_req  <= dd_req;
    o_instr_req <= id_req;

    hpm_ext_events <= i_imem_busy & dc_miss & ic_miss;

    inst_core : entity work.core
        generic map (
            hpm_counters     => hpm_counters,
            hpm_width        => hpm_width,
            time_external    => PRIV_M_INTERRUPTS,
            early_fetch_addr => early_fetch_addr,
            nmi_vector       => nmi_vector,
            nmi_exc_vector   => nmi_exc_vector
        )
        port map (
            i_nmi              => i_nmi,
            i_trace_stall      => i_trace_stall,
            o_rhti             => o_rhti,
            o_rhti_data        => o_rhti_data,
            i_dbg_haltreq      => i_dbg.haltreq,
            i_dbg_resumereq    => i_dbg.resumereq,
            i_dbg_resethaltreq => i_dbg.resethaltreq,
            i_dbg_ackhavereset => i_dbg.ackhavereset,
            i_dbg_instr_valid  => i_dbg.instr_valid,
            i_dbg_instr        => i_dbg.instr,
            i_dbg_data         => i_dbg.data,
            o_dbg_halted       => o_dbg.halted,
            o_dbg_running      => o_dbg.running,
            o_dbg_resumeack    => o_dbg.resumeack,
            o_dbg_havereset    => o_dbg.havereset,
            o_dbg_instr_ready  => o_dbg.instr_ready,
            o_dbg_instr_done   => o_dbg.instr_done,
            o_dbg_instr_err    => o_dbg.instr_err,
            o_dbg_data         => o_dbg.data,
            o_dbg_data_we      => o_dbg.data_we,
            o_trap             => open,
            o_retire           => o_retire,
            o_trap_cause       => open,
            o_trap_pc          => open,
            i_clk              => i_clk_core,
            i_rst              => i_rst,
            o_if_addr          => if_addr,
            o_if_addr_nx       => if_addr_nx,
            o_if_rden          => o_if_rden,
            i_boot_memory_data => i_boot_data,
            i_imem_data        => i_imem_data,
            o_imem_addr2       => imem_addr2,
            o_imem_rden2       => o_imem_rden2,
            i_imem_data2       => i_imem_data2,
            o_dmem_addr        => o_dmem_addr,
            o_dmem_wdata       => o_dmem_wdata,
            i_dmem_rdata       => i_dmem_rdata,
            o_dmem_en          => o_dmem_en,
            o_dmem_wren        => o_dmem_wren,
            o_dmem_rden        => o_dmem_rden,
            o_dmem_byteena     => o_dmem_byteena,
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
            i_irq_software     => i_irq.software,
            i_irq_timer        => i_irq.timer,
            i_mtime            => i_irq.mtime,
            i_irq_external     => i_irq.external,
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

    gen_data_port : if instr_on_bus or data_on_bus or any_peripheral generate
    begin

        inst_interconnect : entity work.ext_interconnect
            generic map (
                periph_count      => periph_count,
                periph_bases      => periph_bases,
                periph_masks      => periph_masks,
                periph_sizes      => window_sizes(periph_masks),
                strict_periph     => strict_periph,
                periph_addr_width => periph_addr_width,
                instr_on_bus      => instr_on_bus,
                instr_base        => INSTR_FIRST,
                instr_last        => INSTR_LAST,
                data_on_bus       => data_on_bus,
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
                o_p_addr      => p_req.addr(periph_addr_width - 1 downto 0),
                o_p_wdata     => p_req.wdata,
                o_p_byteena   => p_req.byteena,
                o_p_we        => p_we,
                o_p_re        => p_re,
                i_p_rdata     => i_periph_rdata
            );

    end generate gen_data_port;

    gen_no_data_port : if not (instr_on_bus or data_on_bus) generate
    begin
        m_ready <= '1';
        m_rdata <= (others => '0');
    end generate gen_no_data_port;

    -- Sem interconexão, nenhum endereço fora das memórias diretas do núcleo tem escravo: o acesso termina em erro.

    gen_no_interconnect : if not (instr_on_bus or data_on_bus or any_peripheral) generate
    begin
        ext_error <= sdram_rden or sdram_wren;
    end generate gen_no_interconnect;

    dc_bypass <= '1' when mem_l1d_bypass and m_addr(ADDR_BITS - 1 downto 12) = mem_l1d_bypass_page else '0';

    -- Com cache de dados, ela fica entre a interconexão e a memória.

    gen_dcache : if (instr_on_bus or data_on_bus) and MEM_L1D generate
    begin

        inst_dcache : entity work.dcache
            generic map (
                size_bits        => mem_l1d_size_bits,
                window_bits      => maximum(cache_window_bits, 26),
                write_through    => true,
                write_buffer     => mem_l1d_write_buffer,
                scratch_kib      => mem_l1d_scratch_kib,
                scratch_base_kib => mem_l1d_scratch_base_kib,
                hit_latency      => mem_l1d_hit_latency,
                instr_base_kib   => boot_kib,
                instr_end_kib    => instr_end_kib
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
                o_d_addr       => dd_req.addr,
                o_d_wdata      => dd_req.wdata,
                o_d_byteena    => dd_req.byteena,
                o_d_rden       => dd_req.rden,
                o_d_wren       => dd_req.wren,
                o_d_advance    => dd_req.advance,
                i_d_ready      => i_data_rsp.ready,
                i_d_rdata      => i_data_rsp.rdata,
                o_d_line       => dd_req.line,
                o_d_wdata_x    => dd_req.wdata_x,
                i_d_rdata_x    => i_data_rsp.rdata_x
            );

    end generate gen_dcache;

    -- Sem cache de dados, o pedido da interconexão segue palavra a palavra, com os endereços do mapa.

    gen_no_dcache : if (instr_on_bus or data_on_bus) and not MEM_L1D generate
    begin
        dd_req.addr    <= m_addr;
        dd_req.wdata   <= m_wdata;
        dd_req.byteena <= m_byteena;
        dd_req.rden    <= m_rden;
        dd_req.wren    <= m_wren;
        dd_req.line    <= '0';
        dd_req.advance <= mem_advance;
        dd_req.wdata_x <= (others => '0');
        m_ready        <= i_data_rsp.ready;
        m_rdata        <= i_data_rsp.rdata;
    end generate gen_no_dcache;

    -- Instruções via porta, com cache: a cache de instruções entre o núcleo e a memória.

    gen_icache : if instr_on_bus and mem_l1i generate
    begin

        inst_icache : entity work.icache
            generic map (
                size_bits      => mem_l1i_size_bits,
                window_bits    => maximum(cache_window_bits, 26),
                instr_base_kib => boot_kib,
                instr_end_kib  => instr_end_kib,
                sel_from_kib   => ic_select_from(fast_mem_l1i_select, boot_kib),
                check_addr     => not fast_mem_l1i_select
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
                o_d_addr       => id_req.addr,
                o_d_rden       => id_req.rden,
                o_d_advance    => id_req.advance,
                i_d_ready      => i_instr_rsp.ready,
                i_d_rdata      => i_instr_rsp.rdata,
                o_d_line       => id_req.line,
                i_d_rdata_x    => i_instr_rsp.rdata_x
            );

    end generate gen_icache;

    -- Sem cache de instruções, o núcleo recebe o que a ponte de busca responde (parada sem instruções no barramento).

    gen_no_icache : if not (instr_on_bus and mem_l1i) generate
    begin
        ic_data  <= i_fetch_rsp.data;
        ic_ready <= i_fetch_rsp.ready;
        ic_miss  <= i_fetch_rsp.miss;
    end generate gen_no_icache;

end architecture behaviour;
