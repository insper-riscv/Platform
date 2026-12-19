-- =============================================================================
-- Depuração do SoC: o Debug Module e o transporte JTAG do Peripherals
--
-- O bloco escolhe o transporte pela constante DBG_JTAG do config_pkg e liga o Debug
-- Module ao hart pelos records soc_dbg_req_t e soc_dbg_rsp_t:
--
--   | DBG_JTAG | Bloco instanciado | Cadeia de teste                                  |
--   | PINS     | jtag_debug        | TCK, TMS, TDI, TRST e TDO, com TAP próprio       |
--   | VIRTUAL  | debug_scan        | os estados da cadeia Virtual JTAG (i_vjtag_*)    |
--   | NONE     | nenhum            | nenhuma: o hart não recebe pedidos               |
--
-- No VIRTUAL a primitiva da FPGA fica no topo, como a da UART e a do display, e o SoC não
-- depende de fornecedor. Sem DBG_MODULE não há instância.
--
-- i_rst é o reset de energização: o Debug Module não é reiniciado pelo ndmreset que ele
-- mesmo pede em o_ndmreset.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use work.config_pkg.all;
use work.soc_pkg.all;

entity soc_debug is
    port (
        -- Clock do sistema, o mesmo do hart.
        i_clk      : in    std_logic;
        -- Reset de energização, ativo em '1'.
        i_rst      : in    std_logic;
        -- Clock de teste (DBG_JTAG = PINS).
        i_tck      : in    std_logic;
        -- Seleção de modo de teste (DBG_JTAG = PINS).
        i_tms      : in    std_logic;
        -- Dado serial de entrada (DBG_JTAG = PINS).
        i_tdi      : in    std_logic;
        -- Reset de teste, ativo em '0' (DBG_JTAG = PINS); sem o pino, fica em '1'.
        i_trst_n   : in    std_logic;
        -- Dado serial de saída; '0' fora de DBG_JTAG = PINS.
        o_tdo      : out   std_logic;
        -- Virtual JTAG (DBG_JTAG = VIRTUAL): clock da cadeia.
        i_vjtag_tck : in    std_logic;
        -- Virtual JTAG: dado vindo do hospedeiro.
        i_vjtag_tdi : in    std_logic;
        -- Virtual JTAG: dado para o hospedeiro; '0' fora de DBG_JTAG = VIRTUAL.
        o_vjtag_tdo : out   std_logic;
        -- Virtual JTAG: registrador de instrução, o do DTM.
        i_vjtag_ir  : in    std_logic_vector(4 downto 0);
        -- Virtual JTAG: estado Capture-DR.
        i_vjtag_cdr : in    std_logic;
        -- Virtual JTAG: estado Shift-DR.
        i_vjtag_sdr : in    std_logic;
        -- Virtual JTAG: estado Update-DR.
        i_vjtag_udr : in    std_logic;
        -- Pedidos ao hart.
        o_dbg      : out   soc_dbg_req_t;
        -- Respostas do hart.
        i_dbg      : in    soc_dbg_rsp_t;
        -- Reset do resto do sistema, pedido pelo depurador.
        o_ndmreset : out   std_logic
    );
end entity soc_debug;

architecture behaviour of soc_debug is

begin

    gen_pins : if DBG_MODULE and DBG_JTAG = PINS generate
    begin

        inst_jtag_debug : entity work.jtag_debug
            port map (
                i_tck          => i_tck,
                i_tms          => i_tms,
                i_tdi          => i_tdi,
                i_trst_n       => i_trst_n,
                o_tdo          => o_tdo,
                i_clk          => i_clk,
                i_rst          => i_rst,
                o_haltreq      => o_dbg.haltreq,
                o_resumereq    => o_dbg.resumereq,
                o_resethaltreq => o_dbg.resethaltreq,
                o_ackhavereset => o_dbg.ackhavereset,
                i_halted       => i_dbg.halted,
                i_running      => i_dbg.running,
                i_resumeack    => i_dbg.resumeack,
                i_havereset    => i_dbg.havereset,
                o_instr_valid  => o_dbg.instr_valid,
                o_instr        => o_dbg.instr,
                i_instr_ready  => i_dbg.instr_ready,
                i_instr_done   => i_dbg.instr_done,
                i_instr_err    => i_dbg.instr_err,
                o_data         => o_dbg.data,
                i_data         => i_dbg.data,
                i_data_we      => i_dbg.data_we,
                o_ndmreset     => o_ndmreset
            );

    end generate gen_pins;

    gen_virtual : if DBG_MODULE and DBG_JTAG = VIRTUAL generate
    begin

        inst_debug_scan : entity work.debug_scan
            port map (
                i_tck          => i_vjtag_tck,
                i_trst_n       => '1',
                i_ir           => i_vjtag_ir,
                i_capture      => i_vjtag_cdr,
                i_shift        => i_vjtag_sdr,
                i_update       => i_vjtag_udr,
                i_tdi          => i_vjtag_tdi,
                o_tdo          => o_vjtag_tdo,
                i_clk          => i_clk,
                i_rst          => i_rst,
                o_haltreq      => o_dbg.haltreq,
                o_resumereq    => o_dbg.resumereq,
                o_resethaltreq => o_dbg.resethaltreq,
                o_ackhavereset => o_dbg.ackhavereset,
                i_halted       => i_dbg.halted,
                i_running      => i_dbg.running,
                i_resumeack    => i_dbg.resumeack,
                i_havereset    => i_dbg.havereset,
                o_instr_valid  => o_dbg.instr_valid,
                o_instr        => o_dbg.instr,
                i_instr_ready  => i_dbg.instr_ready,
                i_instr_done   => i_dbg.instr_done,
                i_instr_err    => i_dbg.instr_err,
                o_data         => o_dbg.data,
                i_data         => i_dbg.data,
                i_data_we      => i_dbg.data_we,
                o_ndmreset     => o_ndmreset
            );

        o_tdo <= '0';

    end generate gen_virtual;

    gen_no_virtual : if not (DBG_MODULE and DBG_JTAG = VIRTUAL) generate
    begin
        o_vjtag_tdo <= '0';
    end generate gen_no_virtual;

    gen_no_debug : if not (DBG_MODULE and DBG_JTAG /= NONE) generate
    begin
        o_dbg      <= SOC_DBG_REQ_IDLE;
        o_ndmreset <= '0';
        o_tdo      <= '0';
    end generate gen_no_debug;

end architecture behaviour;
