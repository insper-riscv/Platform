-- =============================================================================
-- Topo de hardware da plataforma internal-mem para a DE0-CV
--
-- Monta o núcleo com a BOOT_MEMORY, a memória de instruções e a de dados dentro da FPGA, o GPIO do motor
-- mapeado em 0x90000000, a UART em 0xC0000000, o carregador da memória de instruções por JTAG e o PLL de
-- três fases. Os LEDs mostram o estado do PLL, do reset e do carregador. O reset do núcleo
-- é a soma do PLL sem lock, do botão físico (ativo em nível baixo) e do carregador da memória de instruções.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.internal_mem_map_pkg.all;
use work.config_pkg.addr_st;
use work.config_pkg.word_st;
use work.interconnect_pkg.all;

entity core_fpga_test is
    generic (
        -- Quantidade de contadores de eventos do Zihpm (de 0 a 29), com os indices a partir de 3.
        hpm_counters : natural range 0 to 29 := 29;
        -- Largura, em bits, de cada contador de eventos do Zihpm.
        hpm_width    : natural range 0 to 64 := 64
    );
    port (
        -- Clock de 50 MHz da placa, entrada do PLL.
        i_clock_50     : in    std_logic;
        -- Botão físico de reset da placa, ativo em nível baixo ('0' = pressionado).
        i_fpga_reset_n : in    std_logic                    := '1';
        -- Entrada serial da UART (repouso em '1').
        i_uart_rx      : in    std_logic                    := '1';
        -- Saída serial da UART (repouso em '1').
        o_uart_tx      : out   std_logic                    := '1';
        -- Quatro sinais do GPIO que comandam IN1 a IN4 do driver do motor.
        io_motor       : inout std_logic_vector(3 downto 0);
        -- LEDs vermelhos da placa: bit 0 pisca, bits 1 a 4 mostram o estado do PLL, do reset e do carregador da memória de instruções.
        o_ledr         : out   std_logic_vector(9 downto 0) := (others => '0')
    );
end entity core_fpga_test;

architecture behaviour of core_fpga_test is

    -- IF stage: barramento unico compartilhado por BOOT_MEMORY e memória de instruções
    -- (ver rv32im_pipeline_core.vhd is_boot_memory_if/is_boot_memory_d)
    signal if_addr          : addr_st;
    -- Habilitação de leitura da busca de instrução ('1' = lê).
    signal if_rden          : std_logic;
    -- Palavra de instrução lida da BOOT_MEMORY.
    signal boot_memory_data : word_st;
    -- Palavra de instrução lida da memória de instruções.
    signal flash_data       : word_st;

    -- Estagio MEM: leitura da memória de instruções como dado, para o copy-loop de .data
    -- em boot_memory.S (ver rv32im_pipeline_core.vhd flash_addr2). E' a porta B
    -- da unica copia da memória de instruções, que o carregador JTAG assume com o core parado.
    signal flash_addr2 : addr_st;
    -- Habilitação de leitura da segunda porta da memória de instruções ('1' = lê).
    signal flash_rden2 : std_logic;
    -- Palavra de dado lida da segunda porta da memória de instruções (estágio MEM).
    signal flash_data2 : word_st;

    -- Carregador da memória de instruções: sinais entre a porta JTAG e o carregador.
    signal flash_cmd_tog    : std_logic;
    -- Código da operação pedida ao carregador da memória de instruções.
    signal flash_op         : std_logic_vector(3 downto 0);
    -- Endereço do comando enviado ao carregador da memória de instruções pelo JTAG.
    signal flash_cmd_addr   : std_logic_vector(23 downto 0);
    -- Dado do comando enviado ao carregador da memória de instruções pelo JTAG.
    signal flash_cmd_data   : word_st;
    -- Toggle de conclusão do comando, do carregador para o JTAG.
    signal flash_done_tog   : std_logic;
    -- Endereço da resposta do carregador da memória de instruções.
    signal flash_rsp_addr   : std_logic_vector(23 downto 0);
    -- Dado da resposta do carregador da memória de instruções.
    signal flash_rsp_data   : word_st;
    -- Status da resposta do carregador da memória de instruções.
    signal flash_rsp_status : std_logic_vector(7 downto 0);
    -- Core parado pelo carregador: entra no reset do core.
    signal flash_halt       : std_logic;
    -- Porta B da memória de instruções, ja' comutada entre o estagio MEM e o carregador.
    signal flash_address_b  : std_logic_vector(log2_exact(INSTR_STORAGE_BYTES) - 3 downto 0);
    -- Habilitação de leitura da porta B da memória de instruções ('1' = lê).
    signal flash_rden_b     : std_logic;
    -- Habilitação de escrita da porta B da memória de instruções ('1' = escreve).
    signal flash_wren_b     : std_logic;
    -- Dado de escrita da porta B da memória de instruções, vindo do carregador.
    signal flash_data_b     : word_st;

    -- O In-System Memory Content Editor (JTAG) da memória de dados a endereça como um vetor
    -- iniciado em zero e relativo a memory.data_base (ver a docstring de
    -- riscv_tools.htif.word_offset: "relative=True ... o que as primitivas JTAG
    -- do mem_edit esperam"), e não pelo endereço absoluto cru da CPU. Nas rodadas
    -- anteriores do mapa de memória isso funcionava por acaso (data_base era uma
    -- potência de dois igual à largura de endereço da própria memória de dados, então truncar o
    -- endereço cru àquela largura equivalia a subtrair data_base) e quebrou em
    -- silêncio quando deixou de valer (data_base = 0x11000, desalinhado da largura
    -- de 16 bits da memória de dados). Confirmado no hardware: um LED de depuração ligado
    -- direto à escrita de tohost (ram_addr = tohost_addr) acendeu certo, o que
    -- prova que o núcleo escreve o endereço de byte correto, mas as leituras JTAG
    -- (relativas à memória de dados, pela convenção do mem_edit) voltavam sempre 0, porque a
    -- porta de endereço da memória de dados indexava pelo endereço cru sem tradução. A
    -- simulação no GHDL nunca viu isso: o testbench (test_c_program.py) espia o
    -- barramento ram_addr cru em vez de reler o vetor interno da memória de dados por índice
    -- relativo, então essa classe de erro é invisível a ele.
    -- Base da memória de dados em palavras, subtraída do endereço cru para obter o endereço relativo que o JTAG usa.
    constant RAM_BASE_WORD : unsigned(19 downto 0) := to_unsigned(DATA_BASE_KIB * 256, 20);
    -- Endereço de palavra da memória de dados relativo à base da memória de dados, como o JTAG o enxerga.
    signal   ram_word_addr : unsigned(log2_exact(DATA_STORAGE_BYTES) - 3 downto 0);

    -- Endereço de byte do acesso à memória de dados do núcleo.
    signal ram_addr    : addr_st;
    -- Dado de escrita na memória de dados do núcleo.
    signal ram_wdata   : word_st;
    -- Dado lido da memória de dados entregue ao núcleo.
    signal ram_rdata   : word_st;
    -- Habilitação geral da memória de dados do núcleo (estágio MEM).
    signal ram_en      : std_logic;
    -- Habilitação de escrita da memória de dados do núcleo ('1' = escreve).
    signal ram_wren    : std_logic;
    -- Habilitação de leitura da memória de dados do núcleo ('1' = lê).
    signal ram_rden    : std_logic;
    -- Habilitação de bytes da escrita na memória de dados do núcleo.
    signal ram_byteena : std_logic_vector(3 downto 0);

    -- Clock do estágio de busca (IF), primeira fase do gerador de clock.
    signal pll_clk_if      : std_logic;
    -- Clock dos estágios ID, EX e MEM, segunda fase do gerador de clock.
    signal pll_clk_idexmem : std_logic;
    -- Indica que o PLL travou ('1' = travado).
    signal pll_locked      : std_logic;

    -- Mantém core em reset até o PLL estar travado, ou enquanto o
    -- botão físico de reset (i_fpga_reset_n, ativo em nível baixo) for
    -- pressionado o que permite reiniciar o core sem reconfigurar a FPGA
    -- (ex: depois de carregar um novo conteúdo de memória de instruções via JTAG).
    signal core_reset : std_logic;

    -- Pulso de um ciclo de o_trap_take do core (exceção tomada, com ou sem Zicsr).
    signal core_trap : std_logic;
    -- Bandeira que segura o pulso até o próximo reset.
    signal trap_seen : std_logic := '0';

    -- UART memory-mapped em UART_BASE
    signal uart_selected : std_logic;
    -- Escrita na UART ('1' = escreve; janela selecionada e escrita do núcleo).
    signal uart_write    : std_logic;
    -- Leitura da UART ('1' = lê; janela selecionada e leitura do núcleo).
    signal uart_read     : std_logic;
    -- Dado lido da UART.
    signal uart_rdata    : word_st;
    -- Leitura da UART atrasada um ciclo, que acompanha a resposta registrada.
    signal uart_read_d   : std_logic;
    -- Dado lido da UART registrado, devolvido ao núcleo no ciclo seguinte.
    signal uart_rdata_d  : word_st;

    -- GPIO do motor mapeado em MOTOR_BASE.
    signal motor_selected : std_logic;
    -- Escrita no GPIO do motor ('1' = escreve; janela selecionada e escrita do núcleo).
    signal motor_write    : std_logic;
    -- Leitura do GPIO do motor ('1' = lê; janela selecionada e leitura do núcleo).
    signal motor_read     : std_logic;
    -- Dado lido dos registradores do GPIO do motor.
    signal motor_rdata    : word_st;
    -- Leitura do GPIO do motor atrasada um ciclo, que acompanha a resposta registrada.
    signal motor_read_d   : std_logic;
    -- Dado lido do GPIO do motor, estendido e registrado para o núcleo.
    signal motor_rdata_d  : word_st;

    -- Porta externa do core, usada pela janela de periféricos.
    signal sdram_addr    : addr_st;
    -- Dado de escrita do barramento externo do núcleo.
    signal sdram_wdata   : word_st;
    -- Dado lido do barramento externo devolvido ao núcleo.
    signal sdram_rdata   : word_st;
    -- O acesso externo do núcleo não cai em nenhuma janela atendida: falha de acesso.
    signal ext_error     : std_logic;
    -- Habilitação de bytes da escrita no barramento externo.
    signal sdram_byteena : std_logic_vector(3 downto 0);
    -- Habilitação de leitura do barramento externo ('1' = lê).
    signal sdram_rden    : std_logic;
    -- Habilitação de escrita do barramento externo ('1' = escreve).
    signal sdram_wren    : std_logic;

begin

    -- rst era amarrado em '0' antes -- nunca pulsado. gui_pll_auto_reset
    -- esta' "Off" nesta IP (ver pll.vhd), ou seja o PLL NAO tenta
    -- re-travar sozinho se perder o lock por qualquer motivo (ruido de
    -- alimentacao, etc.) -- fica preso ate a FPGA inteira ser
    -- reconfigurada, mesmo que o resto do sistema (JTAG TAP, que e' um
    -- bloco fixo independente desta logica) continue respondendo
    -- normalmente. Ligar ao botao fisico de reset da' um caminho de
    -- recuperacao mais barato que desligar a placa inteira -- se essa
    -- for mesmo a causa da instabilidade intermitente de JTAG vista em
    -- HARDWARE_PROGRAMMING.md/docs/DATA_HARVARD_BUG.md, apertar o botao
    -- deve bastar em vez de precisar de power-cycle completo.
    inst_pll : entity work.pll
        port map (
            refclk   => i_clock_50,
            rst      => not i_fpga_reset_n,
            outclk_0 => pll_clk_if,
            outclk_1 => pll_clk_idexmem,
            outclk_2 => open,
            locked   => pll_locked
        );

    -- O carregador da memória de instruções segura o core em reset enquanto grava a imagem do
    -- proximo teste; liberado, o core reinicia pela BOOT_MEMORY.
    core_reset <= (not pll_locked) or (not i_fpga_reset_n) or flash_halt;

    -- Seleciona a janela de 256 MiB da UART (UART_BASE, do pacote gerado do platform.yaml).
    uart_selected <= '1'
                     when window_hit(sdram_addr, UART_BASE, PERIPH_MASKS(UART_INDEX)) else
                     '0';

    -- Seleciona a janela do GPIO que comanda as quatro entradas do ULN2003.
    motor_selected <= '1'
                      when window_hit(sdram_addr, MOTOR_BASE, PERIPH_MASKS(MOTOR_INDEX)) else
                      '0';

    ext_error  <= (sdram_rden or sdram_wren) and not (uart_selected or motor_selected);
    uart_write <= sdram_wren and uart_selected;
    uart_read  <= sdram_rden and uart_selected;
    motor_write <= sdram_wren and motor_selected;
    motor_read  <= sdram_rden and motor_selected;

    -- Status LEDs -- ver README.md/docs para o mapa completo. Baratos
    -- o bastante pra deixar permanentes (nao so' debug de bring-up):
    -- dao um jeito de ver, so' olhando a placa, se o problema e' antes
    -- (PLL/reset) ou depois (logica do core/software) do reset, sem
    -- precisar de uma sessao JTAG.
    o_ledr(1) <= pll_locked;     -- '1' travado (deveria ficar sempre aceso)
    o_ledr(2) <= i_fpga_reset_n; -- '1' botao de reset fisico solto
    o_ledr(3) <= not core_reset; -- '1' core fora de reset, rodando
    o_ledr(4) <= flash_halt;     -- '1' core parado pelo carregador da memória de instruções
    o_ledr(5) <= trap_seen;      -- '1' core tomou uma exceção desde o último reset

    -- o_trap_take dura um ciclo de clock do core, invisível a olho nu: a bandeira o segura até o reset. O reset é
    -- assíncrono porque o botão também segura a PLL em reset e o clock do core pára, então um clear síncrono nunca o
    -- veria
    proc_trap_seen : process (pll_clk_idexmem, core_reset) is
    begin

        if core_reset = '1' then
            trap_seen <= '0';
        elsif rising_edge(pll_clk_idexmem) then
            if core_trap = '1' then
                trap_seen <= '1';
            end if;
        end if;

    end process proc_trap_seen;

    inst_core : entity work.core
        generic map (
            hpm_counters => hpm_counters,
            hpm_width    => hpm_width
        )
        port map (
            i_clk => pll_clk_idexmem,
            i_rst => core_reset,

            o_if_addr          => if_addr,
            o_if_rden          => if_rden,
            i_boot_memory_data => boot_memory_data,
            i_imem_data        => flash_data,

            o_imem_addr2 => flash_addr2,
            o_imem_rden2 => flash_rden2,
            i_imem_data2 => flash_data2,

            o_dmem_addr    => ram_addr,
            o_dmem_wdata   => ram_wdata,
            i_dmem_rdata   => ram_rdata,
            o_dmem_en      => ram_en,
            o_dmem_wren    => ram_wren,
            o_dmem_rden    => ram_rden,
            o_dmem_byteena => ram_byteena,

            o_ext_addr    => sdram_addr,
            o_ext_wdata   => sdram_wdata,
            o_ext_byteena => sdram_byteena,
            o_ext_rden    => sdram_rden,
            o_ext_wren    => sdram_wren,
            i_ext_rdata   => sdram_rdata,
            i_ext_ready   => '1',
            i_ext_error   => ext_error,
            o_mem_advance => open,

            o_trap_take => core_trap
        );

    inst_uart_peripheral : entity work.uart
        generic map (
            data_width => 32
        )
        port map (
            i_clk      => pll_clk_idexmem,
            i_rst      => core_reset,
            i_data_in  => sdram_wdata,
            i_address  => sdram_addr(3 downto 2),
            i_write    => uart_write,
            i_read     => uart_read,
            o_data_out => uart_rdata,
            o_irq      => open,
            i_uart_rx  => i_uart_rx,
            o_uart_tx  => o_uart_tx
        );

    inst_motor_gpio : entity work.gpio
        generic map (
            pin_count      => 4,
            group_count    => 1,
            member_count   => 4,
            group_sizes    => x"04",
            group_members  => x"03020100",
            pin_dirs       => (7 downto 0 => '0'),
            pin_active_low => (3 downto 0 => '0')
        )
        port map (
            i_clk        => pll_clk_idexmem,
            i_rst        => core_reset,
            i_data_in    => sdram_wdata,
            i_address    => sdram_addr(5 downto 2),
            i_write      => motor_write,
            i_read       => motor_read,
            o_data_out   => motor_rdata,
            o_irq        => open,
            io_gpio_pins => io_motor
        );

    proc_uart_read_pipeline : process (core_reset, pll_clk_idexmem) is
    begin

        if core_reset = '1' then
            uart_read_d  <= '0';
            uart_rdata_d <= (others => '0');
            motor_read_d  <= '0';
            motor_rdata_d <= (others => '0');
        elsif rising_edge(pll_clk_idexmem) then
            uart_read_d  <= uart_read;
            motor_read_d <= motor_read;

            if uart_read = '1' then
                uart_rdata_d <= uart_rdata;
            end if;
            if motor_read = '1' then
                motor_rdata_d <= motor_rdata;
            end if;
        end if;

    end process proc_uart_read_pipeline;

    -- Cada periférico responde no ciclo seguinte da porta externa; a memória de dados interna
    -- permanece dedicada à sua própria porta do core.
    sdram_rdata <= uart_rdata_d when uart_read_d = '1' else
                   motor_rdata_d when motor_read_d = '1' else
                   (others => '0');

    -- BOOT_MEMORY: fixa, gravada uma unica vez (nunca reescrita via JTAG
    -- por teste -- ver config.yaml quartus.boot_memory_mif_target). So'
    -- precisa de porta unica agora -- nada mais le dado direto dela
    -- (ver rv32im_pipeline_core.vhd, estagio MEM so' fala com memória de dados).
    inst_boot_memory : entity work.boot_memory
        generic map (
            size_bytes => BOOT_MEMORY_SIZE_BYTES
        )
        port map (
            i_address => if_addr(log2_exact(BOOT_MEMORY_SIZE_BYTES) - 1 downto 2),
            i_clk     => pll_clk_if,
            i_rden    => if_rden,
            i_wren    => '0',
            i_data    => (others => '0'),
            o_q       => boot_memory_data
        );

    -- Memória de instruções: "firmware" desse teste, uma so' copia de duas portas, reescrita
    -- por teste pelo carregador JTAG (ver config.yaml quartus.instr_write_method)
    -- com o core parado. Porta A: busca de instrucao. Porta B: dado do
    -- estagio MEM (mesmo clock que a memória de dados) ou escrita do carregador.
    -- BOOT_MEMORY continua so' de porta unica.
    inst_flash : entity work.flash
        generic map (
            size_bytes => INSTR_STORAGE_BYTES
        )
        port map (
            i_clk_a     => pll_clk_if,
            i_address_a => if_addr(log2_exact(INSTR_STORAGE_BYTES) - 1 downto 2),
            i_rden_a    => if_rden,
            o_q_a       => flash_data,
            i_clk_b     => pll_clk_idexmem,
            i_address_b => flash_address_b,
            i_rden_b    => flash_rden_b,
            i_wren_b    => flash_wren_b,
            i_data_b    => flash_data_b,
            o_q_b       => flash_data2
        );

    -- Carregador: dono da porta B com o core parado, e quem para o core.
    inst_flash_loader : entity work.flash_loader
        generic map (
            addr_bits => log2_exact(INSTR_STORAGE_BYTES) - 2
        )
        port map (
            i_clk         => pll_clk_idexmem,
            i_rst         => not pll_locked,
            i_cmd_tog     => flash_cmd_tog,
            o_done_tog    => flash_done_tog,
            i_op          => flash_op,
            i_addr        => flash_cmd_addr,
            i_data        => flash_cmd_data,
            o_rsp_addr    => flash_rsp_addr,
            o_rsp_data    => flash_rsp_data,
            o_rsp_status  => flash_rsp_status,
            o_halt        => flash_halt,
            i_mem_address => flash_addr2(log2_exact(INSTR_STORAGE_BYTES) - 1 downto 2),
            i_mem_rden    => flash_rden2,
            o_address_b   => flash_address_b,
            o_rden_b      => flash_rden_b,
            o_wren_b      => flash_wren_b,
            o_data_b      => flash_data_b,
            i_q_b         => flash_data2
        );

    -- Instancia do Virtual JTAG e a porta JTAG do carregador.
    inst_flash_jtag : entity work.flash_jtag_shell
        port map (
            o_cmd_tog    => flash_cmd_tog,
            o_op         => flash_op,
            o_addr       => flash_cmd_addr,
            o_data       => flash_cmd_data,
            i_done_tog   => flash_done_tog,
            i_rsp_addr   => flash_rsp_addr,
            i_rsp_data   => flash_rsp_data,
            i_rsp_status => flash_rsp_status
        );

    -- Word address relative to the data memory (see RAM_BASE_WORD's own comment above)
    ram_word_addr <= resize(unsigned(ram_addr(21 downto 2)) - RAM_BASE_WORD, ram_word_addr'length);

    inst_ram : entity work.ram
        generic map (
            size_bytes => DATA_STORAGE_BYTES
        )
        port map (
            i_address => std_logic_vector(ram_word_addr),
            i_byteena => ram_byteena,
            i_clk     => pll_clk_idexmem,
            i_data    => ram_wdata,
            i_rden    => ram_rden and ram_en,
            i_wren    => ram_wren and ram_en,
            o_q       => ram_rdata
        );

    inst_blink : entity work.blinky
        port map (
            i_clk => i_clock_50,
            o_led => o_ledr(0)
        );

end architecture behaviour;
