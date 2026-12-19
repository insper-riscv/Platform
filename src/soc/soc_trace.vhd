-- =============================================================================
-- Trace do SoC: codificador, funil opcional e o destino
--
-- Com DBG_TRACE no config_pkg, o trace_encoder do Core recebe a RHTI do hart, e o fluxo
-- dele segue para o destino de DBG_TRACE_SINK, passando pelo trace_funnel quando a
-- plataforma tem a janela dele:
--
--   RHTI -> trace_encoder -> [trace_funnel] -> trace_ram_sink (RAM)
--                                           -> trace_pib (PIB)
--                                           -> trace_atb_bridge (ATB)
--
-- Cada componente tem uma janela de 4 KiB na tabela de periféricos, com os registradores
-- da Trace Control Interface, que o programa e o depurador leem e escrevem. O o_stall do
-- codificador volta ao núcleo (i_trace_stall). Sem DBG_TRACE não há instância, o fluxo e
-- os pinos ficam parados e as palavras lidas ficam em zero.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.rhti_pkg.all;
use work.trace_control_pkg.all;
use work.trace_stream_pkg.all;
use work.soc_pkg.all;

entity soc_trace is
    generic (
        -- Número de janelas da tabela de periféricos.
        periph_count : natural;
        -- Índice da janela do codificador.
        te_index     : natural;
        -- Índice da janela do destino em RAM.
        ram_index    : natural;
        -- Há um funil entre o codificador e o destino.
        soc_funnel   : boolean;
        -- Índice da janela do funil.
        funnel_index : natural;
        -- Índice da janela do destino nos pinos.
        pib_index    : natural;
        -- Índice da janela da ponte ATB.
        atb_index    : natural
    );
    port (
        -- Clock do núcleo.
        i_clk       : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst       : in    std_logic;
        -- Interface de instruções da RHTI do hart.
        i_rhti      : in    rhti_instr_t;
        -- Interface de dados da RHTI do hart.
        i_rhti_data : in    rhti_data_t;
        -- Pedido de parada do hart.
        o_stall     : out   std_logic;
        -- Janela de periféricos: endereço, dado e habilitação de bytes.
        i_periph    : in    soc_periph_req_t;
        -- Janela de periféricos: pulso de escrita, um bit por periférico.
        i_periph_we : in    std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: pulso de leitura, um bit por periférico.
        i_periph_re : in    std_logic_vector(periph_count - 1 downto 0);
        -- Palavra lida de cada componente.
        o_rdata     : out   soc_trace_rdata_t;
        -- Relógio de trace dos pinos.
        o_trc_clk   : out   std_logic;
        -- Dados de trace dos pinos.
        o_trc_data  : out   std_logic_vector(maximum(DBG_TRACE_PIB_WIDTH, 1) - 1 downto 0);
        -- ATVALID.
        o_atvalid   : out   std_logic;
        -- ATREADY.
        i_atready   : in    std_logic;
        -- ATDATA.
        o_atdata    : out   std_logic_vector(31 downto 0);
        -- ATBYTES.
        o_atbytes   : out   std_logic_vector(1 downto 0);
        -- ATID.
        o_atid      : out   std_logic_vector(6 downto 0);
        -- AFVALID.
        i_afvalid   : in    std_logic;
        -- AFREADY.
        o_afready   : out   std_logic
    );
end entity soc_trace;

architecture behaviour of soc_trace is

    -- Bits do endereço de palavra de um componente.
    constant WORD_BITS : positive := TR_COMPONENT_ADDR_WIDTH - 2;

    -- Endereço de palavra dentro do bloco de 4 KiB.
    signal address : std_logic_vector(WORD_BITS - 1 downto 0);
    -- Fluxo do codificador.
    signal encoder_stream : trace_stream_t := TRACE_STREAM_NONE;
    -- O fluxo do codificador é aceito.
    signal encoder_ready : std_logic := '1';
    -- Fluxo que chega ao destino.
    signal sink_stream : trace_stream_t := TRACE_STREAM_NONE;
    -- O destino aceita a transferência.
    signal sink_ready : std_logic := '1';

begin

    address <= i_periph.addr(WORD_BITS - 1 downto 0);

    gen_trace : if DBG_TRACE generate
    begin

        inst_encoder : entity work.trace_encoder
            port map (
                i_clk       => i_clk,
                i_rst       => i_rst,
                i_rhti      => i_rhti,
                i_rhti_data => i_rhti_data,
                i_address   => address,
                i_write     => i_periph_we(te_index),
                i_data_in   => i_periph.wdata,
                o_data_out  => o_rdata.encoder,
                o_stream    => encoder_stream,
                i_ready     => encoder_ready,
                o_stall     => o_stall
            );

        gen_funnel : if soc_funnel generate
            -- Fluxos de entrada do funil, um por hart.
            signal inputs : trace_stream_array_t(0 to 0);
            -- Entradas aceitas, uma por hart.
            signal inputs_ready : std_logic_vector(0 to 0);
        begin

            inputs(0)     <= encoder_stream;
            encoder_ready <= inputs_ready(0);

            inst_funnel : entity work.trace_funnel
                generic map (
                    inputs => 1
                )
                port map (
                    i_clk          => i_clk,
                    i_rst          => i_rst,
                    i_address      => address,
                    i_data_in      => i_periph.wdata,
                    i_write        => i_periph_we(funnel_index),
                    o_data_out     => o_rdata.funnel,
                    i_traces       => inputs,
                    o_traces_ready => inputs_ready,
                    o_trace        => sink_stream,
                    i_trace_ready  => sink_ready
                );

        end generate gen_funnel;

        gen_no_funnel : if not soc_funnel generate
        begin
            sink_stream    <= encoder_stream;
            encoder_ready  <= sink_ready;
            o_rdata.funnel <= (others => '0');
        end generate gen_no_funnel;

        gen_ram : if DBG_TRACE_SINK = RAM generate
        begin

            inst_ram_sink : entity work.trace_ram_sink
                port map (
                    i_clk         => i_clk,
                    i_rst         => i_rst,
                    i_address     => address,
                    i_data_in     => i_periph.wdata,
                    i_write       => i_periph_we(ram_index),
                    i_read        => i_periph_re(ram_index),
                    o_data_out    => o_rdata.ram,
                    i_trace       => sink_stream,
                    o_trace_ready => sink_ready
                );

        end generate gen_ram;

        gen_no_ram : if DBG_TRACE_SINK /= RAM generate
        begin
            o_rdata.ram <= (others => '0');
        end generate gen_no_ram;

        gen_pib : if DBG_TRACE_SINK = PIB generate
        begin

            inst_pib : entity work.trace_pib
                port map (
                    i_clk         => i_clk,
                    i_rst         => i_rst,
                    i_address     => address,
                    i_data_in     => i_periph.wdata,
                    i_write       => i_periph_we(pib_index),
                    o_data_out    => o_rdata.pib,
                    i_trace       => sink_stream,
                    o_trace_ready => sink_ready,
                    o_trc_clk     => o_trc_clk,
                    o_trc_data    => o_trc_data
                );

        end generate gen_pib;

        gen_no_pib : if DBG_TRACE_SINK /= PIB generate
        begin
            o_rdata.pib <= (others => '0');
            o_trc_clk   <= '0';
            o_trc_data  <= (others => '0');
        end generate gen_no_pib;

        gen_atb : if DBG_TRACE_SINK = ATB generate
        begin

            inst_atb_bridge : entity work.trace_atb_bridge
                port map (
                    i_clk         => i_clk,
                    i_rst         => i_rst,
                    i_address     => address,
                    i_data_in     => i_periph.wdata,
                    i_write       => i_periph_we(atb_index),
                    o_data_out    => o_rdata.atb,
                    i_trace       => sink_stream,
                    o_trace_ready => sink_ready,
                    o_atvalid     => o_atvalid,
                    i_atready     => i_atready,
                    o_atdata      => o_atdata,
                    o_atbytes     => o_atbytes,
                    o_atid        => o_atid,
                    i_afvalid     => i_afvalid,
                    o_afready     => o_afready
                );

        end generate gen_atb;

        gen_no_atb : if DBG_TRACE_SINK /= ATB generate
        begin
            o_rdata.atb <= (others => '0');
            o_atvalid   <= '0';
            o_atdata    <= (others => '0');
            o_atbytes   <= (others => '0');
            o_atid      <= (others => '0');
            o_afready   <= '0';
        end generate gen_no_atb;

    end generate gen_trace;

    gen_no_trace : if not DBG_TRACE generate
    begin
        o_rdata    <= SOC_TRACE_RDATA_IDLE;
        o_stall    <= '0';
        o_trc_clk  <= '0';
        o_trc_data <= (others => '0');
        o_atvalid  <= '0';
        o_atdata   <= (others => '0');
        o_atbytes  <= (others => '0');
        o_atid     <= (others => '0');
        o_afready  <= '0';
    end generate gen_no_trace;

end architecture behaviour;
