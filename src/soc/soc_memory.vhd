-- =============================================================================
-- Lado das memórias no barramento: roteadores, árbitro e ponte de busca
--
-- O bloco leva os pedidos do hart (cache de instruções ou ponte de busca, e dados) às
-- faces dos chips externos. A face que não existe na plataforma fica parada.
--
--   | instr_on_bus | data_on_bus | Instruções                    | Dados                          |
--   | sim        | sim       | roteador, árbitro e chips     | roteador, chip de RAM          |
--   | sim        | não       | árbitro e chip de FLASH       | roteador, árbitro e FLASH      |
--   | não        | sim       | (memória direta do núcleo)    | direto ao chip de RAM          |
--
-- Sem cache de instruções, a ponte de busca (ifetch_bridge) serve a busca e guarda só a
-- linha corrente.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.soc_pkg.all;

entity soc_memory is
    generic (
        -- A memória de instruções é alcançada pelo barramento.
        instr_on_bus      : boolean;
        -- A memória de dados é alcançada pelo barramento.
        data_on_bus       : boolean;
        -- Existe cache de instruções; sem ela, a ponte de busca.
        mem_l1i           : boolean;
        -- Tamanho da BOOT_MEMORY em KiB, onde a memória de instruções começa.
        boot_kib          : natural;
        -- Fim exclusivo, em KiB, da memória de instruções.
        instr_end_kib       : natural;
        -- Largura da janela de endereços das caches, em bits.
        cache_window_bits : natural range 12 to 29
    );
    port (
        -- Relógio do núcleo.
        i_clk       : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst       : in    std_logic;
        -- Busca de instrução para a ponte de busca.
        i_fetch_req : in    soc_fetch_req_t;
        -- Resposta da ponte de busca.
        o_fetch_rsp : out   soc_fetch_rsp_t;
        -- Lado da memória da cache de instruções.
        i_instr_req : in    soc_mem_req_t;
        -- Resposta à cache de instruções.
        o_instr_rsp : out   soc_mem_rsp_t;
        -- Lado da memória dos dados.
        i_data_req  : in    soc_mem_req_t;
        -- Resposta aos dados.
        o_data_rsp  : out   soc_mem_rsp_t;
        -- Chip de instruções: pedido.
        o_imem_req  : out   soc_mem_req_t;
        -- Chip de instruções: resposta.
        i_imem_rsp  : in    soc_mem_rsp_t;
        -- Chip de RAM, porta de dados: pedido.
        o_dmemd_req  : out   soc_mem_req_t;
        -- Chip de RAM, porta de dados: resposta.
        i_dmemd_rsp  : in    soc_mem_rsp_t;
        -- Chip de RAM, porta de instruções: pedido.
        o_dmemi_req  : out   soc_mem_req_t;
        -- Chip de RAM, porta de instruções: resposta.
        i_dmemi_rsp  : in    soc_mem_rsp_t
    );
end entity soc_memory;

architecture behaviour of soc_memory is

    -- Existe cache de dados no núcleo, do config_pkg.
    constant MEM_L1D : boolean := work.config_pkg.MEM_L1D;

    -- Base da região de instruções, em KiB, nos endereços que o roteador dos dados vê: a cache de dados os
    -- troca pelos do alias das instruções, quando ele cabe no endereço, e sem ela chegam os do mapa.
    constant D_INSTR_BASE_KIB   : natural := pick(MEM_L1D and INSTR_ALIAS_FITS, INSTR_ALIAS_BASE_KIB, boot_kib);
    -- Fim exclusivo da região de instruções, em KiB, nos endereços que o roteador dos dados vê.
    constant D_INSTR_END_KIB    : natural := pick(MEM_L1D and INSTR_ALIAS_FITS, INSTR_ALIAS_END_KIB, instr_end_kib);
    -- Base da região de instruções, em KiB, no roteador da busca: a cache de instruções e a ponte de busca pedem
    -- pelo alias, quando ele cabe no endereço.
    constant I_INSTR_BASE_KIB   : natural := pick(INSTR_ALIAS_FITS, INSTR_ALIAS_BASE_KIB, boot_kib);
    -- Fim exclusivo da região de instruções, em KiB, no roteador da busca.
    constant I_INSTR_END_KIB    : natural := pick(INSTR_ALIAS_FITS, INSTR_ALIAS_END_KIB, instr_end_kib);
    -- Janela, em KiB, do chip da FLASH no roteador dos dados.
    constant D_INSTR_WINDOW_KIB : natural := data_instr_window_kib(MEM_L1D, boot_kib, instr_end_kib);
    -- Janela, em KiB, do chip da FLASH no roteador da busca.
    constant I_INSTR_WINDOW_KIB : natural := fetch_instr_window_kib(instr_end_kib);

    -- Pedido e resposta da cache de instruções, ou da ponte de busca, ao roteador e ao árbitro.
    signal id_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Resposta ao pedido das instruções.
    signal id_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;
    -- Saída da ponte de busca para o núcleo.
    signal fetch_rsp : soc_fetch_rsp_t := SOC_FETCH_RSP_IDLE;
    -- Resposta aos dados.
    signal dd_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;

    -- Roteadores por região (as duas memórias externas): lado do chip de RAM de cada um.
    signal si_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Resposta ao roteador da busca.
    signal si_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;
    -- Roteador dos dados para o chip de RAM.
    signal sd_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Resposta ao roteador dos dados.
    signal sd_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;

    -- Árbitro do chip de FLASH: lado A, das instruções.
    signal fa_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Resposta ao lado A.
    signal fa_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;
    -- Árbitro do chip de FLASH: lado B, dos dados.
    signal fb_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;
    -- Resposta ao lado B.
    signal fb_rsp : soc_mem_rsp_t := SOC_MEM_RSP_IDLE;
    -- Saída do árbitro para o chip de FLASH.
    signal fc_req : soc_mem_req_t := SOC_MEM_REQ_IDLE;

begin

    o_fetch_rsp <= fetch_rsp;
    o_instr_rsp <= id_rsp;
    o_data_rsp  <= dd_rsp;
    o_imem_req  <= fc_req;

    -- Instruções via porta, sem cache: a ponte de busca, que guarda só a linha corrente.

    gen_ifetch : if instr_on_bus and not mem_l1i generate
    begin

        inst_ifetch : entity work.ifetch_bridge
            generic map (
                fetch_line     => true,
                window_bits    => maximum(cache_window_bits, 26),
                instr_base_kib => boot_kib,
                instr_end_kib  => instr_end_kib
            )
            port map (
                i_clk        => i_clk,
                i_rst        => i_rst,
                i_addr       => i_fetch_req.addr,
                i_sel        => i_fetch_req.sel,
                o_ready      => fetch_rsp.ready,
                o_data       => fetch_rsp.data,
                i_invalidate => i_fetch_req.inval,
                o_miss       => fetch_rsp.miss,
                o_d_addr     => id_req.addr,
                o_d_rden     => id_req.rden,
                o_d_advance  => id_req.advance,
                i_d_ready    => id_rsp.ready,
                i_d_rdata    => id_rsp.rdata,
                o_d_line     => id_req.line,
                i_d_rdata_x  => id_rsp.rdata_x
            );

    end generate gen_ifetch;

    -- Com cache de instruções, o pedido vem dela.

    gen_cached_fetch : if instr_on_bus and mem_l1i generate
    begin
        id_req <= i_instr_req;
    end generate gen_cached_fetch;

    -- Sem a memória de instruções via porta, a face do chip de FLASH fica parada.

    gen_flash_idle : if not instr_on_bus generate
    begin
        fc_req <= SOC_MEM_REQ_IDLE;
    end generate gen_flash_idle;

    -- Só a memória de dados via porta: o lado da memória dos dados fala direto com o chip de RAM.

    gen_direct_data : if data_on_bus and not instr_on_bus generate
    begin
        o_dmemd_req <= i_data_req;
        dd_rsp     <= i_dmemd_rsp;
    end generate gen_direct_data;

    -- Sem a memória de dados via porta, a face do chip de RAM dos dados fica parada.

    gen_ramd_idle : if not data_on_bus generate
    begin
        o_dmemd_req <= SOC_MEM_REQ_IDLE;
    end generate gen_ramd_idle;

    -- A porta de instruções do chip de RAM só existe com as duas memórias via porta.

    gen_rami_idle : if not (instr_on_bus and data_on_bus) generate
    begin
        o_dmemi_req <= SOC_MEM_REQ_IDLE;
    end generate gen_rami_idle;

    -- Só a memória de instruções via porta: o roteador leva os dados das instruções ao chip, e o que cai fora dela
    -- responde zero.

    gen_instr_only : if instr_on_bus and not data_on_bus generate
    begin
        sd_rsp <= (ready => '1', rdata => (others => '0'), rdata_x => (others => '0'));
        fa_req <= id_req;
        id_rsp <= fa_rsp;
    end generate gen_instr_only;

    -- A memória de instruções via porta: o roteador dos dados e o árbitro entre a busca e os dados no chip de FLASH.

    gen_instr_path : if instr_on_bus generate
    begin

        inst_router_d : entity work.mem_region_router
            generic map (
                instr_base_kib   => D_INSTR_BASE_KIB,
                instr_end_kib    => D_INSTR_END_KIB,
                instr_window_kib => D_INSTR_WINDOW_KIB,
                hold_rdata       => not MEM_L1D
            )
            port map (
                i_clk          => i_clk,
                i_rst          => i_rst,
                i_addr         => i_data_req.addr,
                i_wdata        => i_data_req.wdata,
                i_byteena      => i_data_req.byteena,
                i_rden         => i_data_req.rden,
                i_wren         => i_data_req.wren,
                i_line         => i_data_req.line,
                i_wdata_x      => i_data_req.wdata_x,
                i_advance      => i_data_req.advance,
                o_ready        => dd_rsp.ready,
                o_rdata        => dd_rsp.rdata,
                o_rdata_x      => dd_rsp.rdata_x,
                o_s_addr       => sd_req.addr,
                o_s_wdata      => sd_req.wdata,
                o_s_byteena    => sd_req.byteena,
                o_s_rden       => sd_req.rden,
                o_s_wren       => sd_req.wren,
                o_s_line       => sd_req.line,
                o_s_wdata_x    => sd_req.wdata_x,
                o_s_advance    => sd_req.advance,
                i_s_ready      => sd_rsp.ready,
                i_s_rdata      => sd_rsp.rdata,
                i_s_rdata_x    => sd_rsp.rdata_x,
                o_imem_addr    => fb_req.addr,
                o_imem_rden    => fb_req.rden,
                o_imem_line    => fb_req.line,
                o_imem_advance => fb_req.advance,
                i_imem_ready   => fb_rsp.ready,
                i_imem_rdata   => fb_rsp.rdata,
                i_imem_rdata_x => fb_rsp.rdata_x
            );

        inst_flash_arbiter : entity work.flash_arbiter
            port map (
                i_clk       => i_clk,
                i_rst       => i_rst,
                i_a_addr    => fa_req.addr,
                i_a_rden    => fa_req.rden,
                i_a_line    => fa_req.line,
                i_a_advance => fa_req.advance,
                o_a_ready   => fa_rsp.ready,
                o_a_rdata   => fa_rsp.rdata,
                o_a_rdata_x => fa_rsp.rdata_x,
                i_b_addr    => fb_req.addr,
                i_b_rden    => fb_req.rden,
                i_b_line    => fb_req.line,
                i_b_advance => fb_req.advance,
                o_b_ready   => fb_rsp.ready,
                o_b_rdata   => fb_rsp.rdata,
                o_b_rdata_x => fb_rsp.rdata_x,
                o_addr      => fc_req.addr,
                o_rden      => fc_req.rden,
                o_line      => fc_req.line,
                o_advance   => fc_req.advance,
                i_ready     => i_imem_rsp.ready,
                i_rdata     => i_imem_rsp.rdata,
                i_rdata_x   => i_imem_rsp.rdata_x
            );

    end generate gen_instr_path;

    -- As duas memórias via porta: o roteador da busca separa as instruções do chip de RAM, e o dos dados
    -- entrega o que não é instrução ao chip.

    gen_routed : if instr_on_bus and data_on_bus generate
    begin

        inst_router_i : entity work.mem_region_router
            generic map (
                instr_base_kib   => I_INSTR_BASE_KIB,
                instr_end_kib    => I_INSTR_END_KIB,
                instr_window_kib => I_INSTR_WINDOW_KIB
            )
            port map (
                i_clk          => i_clk,
                i_rst          => i_rst,
                i_addr         => id_req.addr,
                i_wdata        => (others => '0'),
                i_byteena      => (others => '0'),
                i_rden         => id_req.rden,
                i_wren         => '0',
                i_line         => id_req.line,
                i_advance      => id_req.advance,
                o_ready        => id_rsp.ready,
                o_rdata        => id_rsp.rdata,
                o_rdata_x      => id_rsp.rdata_x,
                o_s_addr       => si_req.addr,
                o_s_wdata      => si_req.wdata,
                o_s_byteena    => si_req.byteena,
                o_s_rden       => si_req.rden,
                o_s_wren       => si_req.wren,
                o_s_line       => si_req.line,
                o_s_wdata_x    => si_req.wdata_x,
                o_s_advance    => si_req.advance,
                i_s_ready      => si_rsp.ready,
                i_s_rdata      => si_rsp.rdata,
                i_s_rdata_x    => si_rsp.rdata_x,
                o_imem_addr    => fa_req.addr,
                o_imem_rden    => fa_req.rden,
                o_imem_line    => fa_req.line,
                o_imem_advance => fa_req.advance,
                i_imem_ready   => fa_rsp.ready,
                i_imem_rdata   => fa_rsp.rdata,
                i_imem_rdata_x => fa_rsp.rdata_x
            );

        o_dmemd_req <= sd_req;
        sd_rsp     <= i_dmemd_rsp;

        -- A porta de instruções do chip de RAM só lê: os campos de escrita ficam parados.
        o_dmemi_req.addr    <= si_req.addr;
        o_dmemi_req.rden    <= si_req.rden;
        o_dmemi_req.line    <= si_req.line;
        o_dmemi_req.advance <= si_req.advance;
        o_dmemi_req.wdata   <= (others => '0');
        o_dmemi_req.byteena <= (others => '0');
        o_dmemi_req.wren    <= '0';
        o_dmemi_req.wdata_x <= (others => '0');
        si_rsp             <= i_dmemi_rsp;

    end generate gen_routed;

end architecture behaviour;
