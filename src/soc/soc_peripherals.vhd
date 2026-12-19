-- =============================================================================
-- Periféricos do SoC: GPIO, display, UARTs, controlador de FLASH, temporizadores e externos
--
-- Cada periférico fica na sua janela (o bit dele em i_periph_we e i_periph_re e a fatia
-- dele em o_periph_rdata) e, com interrupção, na sua linha de o_irq_lines. O CLINT e o
-- PLIC são do soc_interrupts, e o bloco só põe as palavras lidas deles nas fatias. Um
-- periférico ausente deixa a saída em zero e o dado lido da janela em zero, como uma
-- janela sem dispositivo. A polaridade dos pinos é resolvida aqui, por generic.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.interconnect_pkg.all;
use work.soc_pkg.all;

entity soc_peripherals is
    generic (
        -- Número de janelas da tabela de periféricos.
        periph_count        : natural;
        -- Índice do CLINT na tabela de periféricos.
        clint_index         : natural;
        -- Índice do PLIC na tabela de periféricos.
        plic_index          : natural;
        -- Número de fontes do PLIC.
        plic_n_sources      : positive range 6 to 1023;
        -- Existe o controlador de FLASH.
        soc_flash_ctrl      : boolean;
        -- Índice do controlador de FLASH.
        flash_ctrl_index    : natural;
        -- Índice de cada temporizador de uso geral.
        timer_indices       : integer_vector;
        -- Fonte do PLIC de cada temporizador.
        timer_irq_ids       : integer_vector;
        -- Índice de cada periférico externo.
        ext_indices         : integer_vector;
        -- Fonte do PLIC de cada periférico externo.
        ext_irq_ids         : integer_vector;
        -- Largura do endereço de palavra dos periféricos externos.
        ext_addr_width      : positive range 1 to 26;
        -- O papel das chaves existe.
        soc_switches        : boolean;
        -- Índice das chaves.
        switches_index      : natural;
        -- Número de chaves.
        switches_width      : natural range 0 to 32;
        -- Chaves ativas em nível baixo no pino.
        switches_active_low : boolean;
        -- O papel dos botões existe.
        soc_keys            : boolean;
        -- Índice dos botões.
        keys_index          : natural;
        -- Número de botões.
        keys_width          : natural range 0 to 32;
        -- Botões ativos em nível baixo no pino.
        keys_active_low     : boolean;
        -- O papel do display existe.
        soc_display         : boolean;
        -- Índice do display.
        display_index       : natural;
        -- Número de dígitos do display.
        display_digits      : natural range 0 to 8;
        -- Segmentos acesos em nível baixo no pino.
        display_active_low  : boolean;
        -- Existe a UART via JTAG.
        soc_uart_jtag       : boolean;
        -- Índice da UART via JTAG.
        uart_jtag_index     : natural;
        -- Existe a UART via pinos.
        soc_uart_pins       : boolean;
        -- Índice da UART via pinos.
        uart_pins_index     : natural;
        -- Inverte o nível do pino de transmissão.
        uart_tx_invert      : boolean;
        -- Inverte o nível do pino de recepção.
        uart_rx_invert      : boolean;
        -- Fonte do PLIC da UART via pinos.
        uart_pins_irq_id    : natural;
        -- Fonte do PLIC da UART via JTAG.
        uart_jtag_irq_id    : natural;
        -- Fonte do PLIC das chaves.
        switches_irq_id     : natural;
        -- Fonte do PLIC dos botões.
        keys_irq_id         : natural;
        -- Fonte do PLIC do controlador de FLASH.
        flash_ctrl_irq_id   : natural;
        -- Existe o codificador de trace.
        trace_encoder       : boolean;
        -- Índice do codificador de trace.
        trace_te_index      : natural;
        -- Existe o destino de trace em RAM.
        trace_ram           : boolean;
        -- Índice do destino em RAM.
        trace_ram_index     : natural;
        -- Existe o funil de trace.
        trace_funnel        : boolean;
        -- Índice do funil.
        trace_funnel_index  : natural;
        -- Existe o destino de trace nos pinos.
        trace_pib           : boolean;
        -- Índice do destino nos pinos.
        trace_pib_index     : natural;
        -- Existe a ponte ATB.
        trace_atb           : boolean;
        -- Índice da ponte ATB.
        trace_atb_index     : natural
    );
    port (
        -- Relógio do núcleo.
        i_clk               : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst               : in    std_logic;
        -- Janela de periféricos: endereço, dado e habilitação de bytes.
        i_periph            : in    soc_periph_req_t;
        -- Janela de periféricos: pulso de escrita, um bit por periférico.
        i_periph_we         : in    std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: pulso de leitura, um bit por periférico.
        i_periph_re         : in    std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: dados lidos, 32 bits por periférico.
        o_periph_rdata      : out   std_logic_vector(periph_count * XLEN - 1 downto 0);
        -- Palavra lida da janela do CLINT.
        i_clint_rdata       : in    word_st;
        -- Palavra lida da janela do PLIC.
        i_plic_rdata        : in    word_st;
        -- Palavras lidas das janelas dos componentes de trace.
        i_trace_rdata       : in    soc_trace_rdata_t;
        -- Linhas de interrupção para o PLIC; uma ausente fica em zero.
        o_irq_lines         : out   std_logic_vector(plic_n_sources downto 1);
        -- Chaves (pinos do GPIO).
        io_switches         : inout std_logic_vector(switches_width - 1 downto 0);
        -- Botões (pinos do GPIO).
        io_keys             : inout std_logic_vector(keys_width - 1 downto 0);
        -- Segmentos dos displays.
        o_display_hex       : out   std_logic_vector(7 * display_digits - 1 downto 0);
        -- Valor do registrador do display.
        o_display_value     : out   std_logic_vector(4 * display_digits - 1 downto 0);
        -- Virtual JTAG do display: clock da cadeia.
        i_display_tck       : in    std_logic;
        -- Virtual JTAG do display: dado vindo do hospedeiro.
        i_display_tdi       : in    std_logic;
        -- Virtual JTAG do display: dado para o hospedeiro.
        o_display_tdo       : out   std_logic;
        -- Virtual JTAG do display: registrador de instrução.
        i_display_ir_in     : in    std_logic_vector(1 downto 0);
        -- Virtual JTAG do display: estado Capture-DR.
        i_display_state_cdr : in    std_logic;
        -- Virtual JTAG do display: estado Shift-DR.
        i_display_state_sdr : in    std_logic;
        -- Virtual JTAG do display: estado Update-DR.
        i_display_state_udr : in    std_logic;
        -- Virtual JTAG do display: estado Update-IR.
        i_display_state_uir : in    std_logic;
        -- Bandeira de falha do display.
        o_display_fail      : out   std_logic;
        -- Virtual JTAG da UART: clock da cadeia.
        i_uart_tck          : in    std_logic;
        -- Virtual JTAG da UART: dado vindo do hospedeiro.
        i_uart_tdi          : in    std_logic;
        -- Virtual JTAG da UART: dado para o hospedeiro.
        o_uart_tdo          : out   std_logic;
        -- Virtual JTAG da UART: registrador de instrução.
        i_uart_ir_in        : in    std_logic_vector(1 downto 0);
        -- Virtual JTAG da UART: estado Capture-DR.
        i_uart_state_cdr    : in    std_logic;
        -- Virtual JTAG da UART: estado Shift-DR.
        i_uart_state_sdr    : in    std_logic;
        -- Virtual JTAG da UART: estado Update-DR.
        i_uart_state_udr    : in    std_logic;
        -- Virtual JTAG da UART: estado Update-IR.
        i_uart_state_uir    : in    std_logic;
        -- Linha serial de recepção da UART via pinos.
        i_uart_rx           : in    std_logic;
        -- Linha serial de transmissão da UART via pinos.
        o_uart_tx           : out   std_logic;
        -- Controlador de FLASH: pulso que entrega um comando ao chip.
        o_flash_cmd_valid   : out   std_logic;
        -- Controlador de FLASH: código do comando.
        o_flash_cmd_op      : out   std_logic_vector(2 downto 0);
        -- Controlador de FLASH: endereço de byte do comando.
        o_flash_cmd_addr    : out   addr_st;
        -- Controlador de FLASH: chip ocupado.
        i_flash_cmd_busy    : in    std_logic;
        -- Controlador de FLASH: latch de escrita armado.
        i_flash_cmd_wel     : in    std_logic;
        -- Controlador de FLASH: último comando recusado.
        i_flash_cmd_refused : in    std_logic;
        -- Controlador de FLASH: índice da palavra do buffer de página.
        i_flash_buf_idx     : in    std_logic_vector(5 downto 0);
        -- Controlador de FLASH: palavra do buffer de página.
        o_flash_buf_data    : out   word_st;
        -- Periféricos externos: endereço de palavra dentro da janela.
        o_ext_addr          : out   std_logic_vector(ext_addr_width - 1 downto 0);
        -- Periféricos externos: dado de escrita.
        o_ext_wdata         : out   word_st;
        -- Periféricos externos: habilitação de bytes da escrita.
        o_ext_byteena       : out   std_logic_vector(3 downto 0);
        -- Periféricos externos: pulso de escrita, um bit por periférico.
        o_ext_we            : out   std_logic_vector(count_of(ext_indices) - 1 downto 0);
        -- Periféricos externos: pulso de leitura, um bit por periférico.
        o_ext_re            : out   std_logic_vector(count_of(ext_indices) - 1 downto 0);
        -- Periféricos externos: dado lido, 32 bits por periférico.
        i_ext_rdata         : in    std_logic_vector(count_of(ext_indices) * XLEN - 1 downto 0);
        -- Periféricos externos: linha de interrupção, um bit por periférico.
        i_ext_irq           : in    std_logic_vector(count_of(ext_indices) - 1 downto 0)
    );
end entity soc_peripherals;

architecture behaviour of soc_peripherals is

    -- Número de temporizadores de uso geral.
    constant TIMER_N : natural := count_of(timer_indices);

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

    -- Linhas de interrupção dos periféricos para o PLIC; uma ausente fica em zero.
    signal irq_lines : std_logic_vector(plic_n_sources downto 1) := (others => '0');
    -- Interrupção de overflow de cada temporizador, na ordem de timer_indices.
    signal timer_irq : std_logic_vector(timer_indices'low to timer_indices'low + last_index(TIMER_N)) :=
        (others => '0');
    -- Interrupção das chaves.
    signal switches_irq : std_logic;
    -- Interrupção dos botões.
    signal keys_irq : std_logic;
    -- Interrupção da UART via JTAG.
    signal uart_jtag_irq : std_logic;
    -- Interrupção do controlador de FLASH.
    signal flash_irq : std_logic;
    -- Interrupção da UART via pinos.
    signal uart_pins_irq : std_logic;
    -- Janela de periféricos: dados lidos, 32 bits por periférico.
    signal p_rdata   : std_logic_vector(periph_count * XLEN - 1 downto 0) := (others => '0');

begin

    o_irq_lines    <= irq_lines;
    o_periph_rdata <= p_rdata;

    gen_interrupt_rdata : if work.config_pkg.PRIV_M_INTERRUPTS generate
    begin
        p_rdata(XLEN * clint_index + XLEN - 1 downto XLEN * clint_index) <= i_clint_rdata;
        p_rdata(XLEN * plic_index + XLEN - 1 downto XLEN * plic_index)   <= i_plic_rdata;
    end generate gen_interrupt_rdata;

    gen_trace_encoder_rdata : if trace_encoder generate
    begin
        p_rdata(XLEN * trace_te_index + XLEN - 1 downto XLEN * trace_te_index) <= i_trace_rdata.encoder;
    end generate gen_trace_encoder_rdata;

    gen_trace_ram_rdata : if trace_ram generate
    begin
        p_rdata(XLEN * trace_ram_index + XLEN - 1 downto XLEN * trace_ram_index) <= i_trace_rdata.ram;
    end generate gen_trace_ram_rdata;

    gen_trace_funnel_rdata : if trace_funnel generate
    begin
        p_rdata(XLEN * trace_funnel_index + XLEN - 1 downto XLEN * trace_funnel_index) <= i_trace_rdata.funnel;
    end generate gen_trace_funnel_rdata;

    gen_trace_pib_rdata : if trace_pib generate
    begin
        p_rdata(XLEN * trace_pib_index + XLEN - 1 downto XLEN * trace_pib_index) <= i_trace_rdata.pib;
    end generate gen_trace_pib_rdata;

    gen_trace_atb_rdata : if trace_atb generate
    begin
        p_rdata(XLEN * trace_atb_index + XLEN - 1 downto XLEN * trace_atb_index) <= i_trace_rdata.atb;
    end generate gen_trace_atb_rdata;

    -- Cada interrupção vai à linha do PLIC que a tabela dá ao periférico; fonte zero a deixa sem linha. Uma fonte
    -- acima de plic_n_sources não é ligada aqui, para a asserção do soc a recusar com o nome do generic.

    gen_switches_line : if soc_switches and switches_irq_id > 0 and switches_irq_id <= plic_n_sources generate
    begin
        irq_lines(switches_irq_id) <= switches_irq;
    end generate gen_switches_line;

    gen_keys_line : if soc_keys and keys_irq_id > 0 and keys_irq_id <= plic_n_sources generate
    begin
        irq_lines(keys_irq_id) <= keys_irq;
    end generate gen_keys_line;

    gen_uart_jtag_line : if soc_uart_jtag and uart_jtag_irq_id > 0 and uart_jtag_irq_id <= plic_n_sources generate
    begin
        irq_lines(uart_jtag_irq_id) <= uart_jtag_irq;
    end generate gen_uart_jtag_line;

    gen_flash_line : if soc_flash_ctrl and flash_ctrl_irq_id > 0 and flash_ctrl_irq_id <= plic_n_sources generate
    begin
        irq_lines(flash_ctrl_irq_id) <= flash_irq;
    end generate gen_flash_line;

    gen_uart_pins_line : if soc_uart_pins and uart_pins_irq_id > 0 and uart_pins_irq_id <= plic_n_sources generate
    begin
        irq_lines(uart_pins_irq_id) <= uart_pins_irq;
    end generate gen_uart_pins_line;

    gen_switches : if soc_switches generate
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
                i_clk        => i_clk,
                i_rst        => i_rst,
                i_data_in    => i_periph.wdata,
                i_address    => i_periph.addr(3 downto 0),
                i_write      => i_periph_we(switches_index),
                i_read       => i_periph_re(switches_index),
                o_data_out   => p_rdata(XLEN * switches_index + XLEN - 1 downto XLEN * switches_index),
                o_irq        => switches_irq,
                io_gpio_pins => io_switches
            );

    end generate gen_switches;

    gen_keys : if soc_keys generate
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
                i_clk        => i_clk,
                i_rst        => i_rst,
                i_data_in    => i_periph.wdata,
                i_address    => i_periph.addr(3 downto 0),
                i_write      => i_periph_we(keys_index),
                i_read       => i_periph_re(keys_index),
                o_data_out   => p_rdata(XLEN * keys_index + XLEN - 1 downto XLEN * keys_index),
                o_irq        => keys_irq,
                io_gpio_pins => io_keys
            );

    end generate gen_keys;

    gen_display : if soc_display generate
    begin

        inst_display : entity work.seg_display
            generic map (
                digits => display_digits, active_low => display_active_low
            )
            port map (
                i_clk       => i_clk,
                i_rst       => i_rst,
                i_address   => i_periph.addr(7 downto 0),
                i_data_in   => i_periph.wdata,
                i_write     => i_periph_we(display_index),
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

    -- O console é um só bloco de periférico; o backend ("jtag" ou "pins") é a escolha da instância.

    gen_uart_jtag : if soc_uart_jtag generate
    begin

        inst_uart_jtag : entity work.console
            generic map (
                backend => "jtag"
            )
            port map (
                i_clk       => i_clk,
                i_rst       => i_rst,
                i_addr      => i_periph.addr(7 downto 0),
                i_wdata     => i_periph.wdata,
                i_we        => i_periph_we(uart_jtag_index),
                i_re        => i_periph_re(uart_jtag_index),
                o_rdata     => p_rdata(XLEN * uart_jtag_index + XLEN - 1 downto XLEN * uart_jtag_index),
                o_irq       => uart_jtag_irq,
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
                i_clk       => i_clk,
                i_rst       => i_rst,
                i_data_in   => i_periph.wdata,
                i_address   => i_periph.addr(2 downto 0),
                i_write     => i_periph_we(flash_ctrl_index),
                i_read      => i_periph_re(flash_ctrl_index),
                o_data_out  => p_rdata(XLEN * flash_ctrl_index + XLEN - 1 downto XLEN * flash_ctrl_index),
                o_irq       => flash_irq,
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

    gen_no_display : if not soc_display generate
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

    -- Um temporizador por linha da tabela: cada um na sua janela (we, re e a fatia de p_rdata do índice dele) e,
    -- com fonte diferente de zero, na sua linha do PLIC.
    gen_timer : for t in timer_indices'low to timer_indices'low + TIMER_N - 1 generate
        -- Posição da fonte do PLIC deste temporizador em timer_irq_ids.
        constant IRQ_POS : natural := timer_irq_ids'low + (t - timer_indices'low);
        -- Índice da janela deste temporizador na tabela de periféricos.
        constant WINDOW  : natural := timer_indices(t);
    begin

        inst_timer : entity work.timer
            port map (
                i_clk      => i_clk,
                i_rst      => i_rst,
                i_data_in  => i_periph.wdata,
                i_address  => i_periph.addr(2 downto 0),
                i_write    => i_periph_we(WINDOW),
                i_read     => i_periph_re(WINDOW),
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
    o_ext_addr    <= i_periph.addr(ext_addr_width - 1 downto 0);
    o_ext_wdata   <= i_periph.wdata;
    o_ext_byteena <= i_periph.byteena;

    gen_ext : for e in 0 to count_of(ext_indices) - 1 generate
        -- Índice da janela deste periférico na tabela de periféricos.
        constant WINDOW  : natural := ext_indices(ext_indices'low + e);
        -- Fonte do PLIC deste periférico.
        constant IRQ_SRC : natural := ext_irq_ids(ext_irq_ids'low + e);
    begin

        o_ext_we(e) <= i_periph_we(WINDOW);
        o_ext_re(e) <= i_periph_re(WINDOW);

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
                backend   => "pins",
                tx_invert => uart_tx_invert,
                rx_invert => uart_rx_invert
            )
            port map (
                i_clk   => i_clk,
                i_rst   => i_rst,
                i_addr  => i_periph.addr(7 downto 0),
                i_wdata => i_periph.wdata,
                i_we    => i_periph_we(uart_pins_index),
                i_re    => i_periph_re(uart_pins_index),
                o_rdata => p_rdata(XLEN * uart_pins_index + XLEN - 1 downto XLEN * uart_pins_index),
                o_irq   => uart_pins_irq,
                i_rx    => i_uart_rx,
                o_tx    => o_uart_tx,
                o_tdo   => open
            );

    end generate gen_uart_pins;

end architecture behaviour;
