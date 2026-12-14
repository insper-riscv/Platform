-- =============================================================================
-- Interrupções de máquina do SoC: CLINT e PLIC
--
-- O bloco liga o CLINT e o controlador de interrupção externa às janelas deles e entrega
-- as três linhas ao hart, direto ou por um registrador (registered_irqs). Os dois ficam
-- no domínio de clock do núcleo, sem sincronizador. Sem PRIV_M_INTERRUPTS no config_pkg
-- não há instância, e as linhas ficam em zero.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.soc_pkg.all;

entity soc_interrupts is
    generic (
        -- Número de janelas da tabela de periféricos.
        periph_count       : natural;
        -- Ciclos de clock do núcleo por incremento do mtime do CLINT.
        clint_tick_cycles  : positive;
        -- Índice do CLINT na tabela de periféricos.
        clint_index        : natural;
        -- Índice do PLIC na tabela de periféricos.
        plic_index         : natural;
        -- Número de fontes do PLIC.
        plic_n_sources     : positive range 6 to 1023;
        -- Largura da prioridade e do limiar do PLIC, em bits.
        plic_priority_bits : positive range 1 to 32;
        -- Largura do endereço de palavra da janela do PLIC.
        plic_addr_width    : positive range 20 to 26;
        -- As linhas de interrupção entram no núcleo por um registrador.
        registered_irqs    : boolean
    );
    port (
        -- Relógio do núcleo.
        i_clk         : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst         : in    std_logic;
        -- Janela de periféricos: endereço, dado e habilitação de bytes.
        i_periph      : in    soc_periph_req_t;
        -- Janela de periféricos: pulso de escrita, um bit por periférico.
        i_periph_we   : in    std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: pulso de leitura, um bit por periférico.
        i_periph_re   : in    std_logic_vector(periph_count - 1 downto 0);
        -- Palavra lida da janela do CLINT.
        o_clint_rdata : out   word_st;
        -- Palavra lida da janela do PLIC.
        o_plic_rdata  : out   word_st;
        -- Linhas de interrupção dos periféricos, a fonte 1 no bit 1.
        i_sources     : in    std_logic_vector(plic_n_sources downto 1);
        -- Interrupções de máquina e mtime para o hart.
        o_irq         : out   soc_irq_t
    );
end entity soc_interrupts;

architecture behaviour of soc_interrupts is

    -- Interrupções como saem do CLINT e do PLIC, e o mtime.
    signal irq   : soc_irq_t := SOC_IRQ_IDLE;
    -- As três linhas como o hart as recebe (direto, ou por um registrador com registered_irqs).
    signal irq_q : soc_irq_t := SOC_IRQ_IDLE;

begin

    o_irq.software <= irq_q.software;
    o_irq.timer    <= irq_q.timer;
    o_irq.external <= irq_q.external;
    o_irq.mtime    <= irq.mtime;

    gen_irq_direct : if not registered_irqs generate
    begin
        irq_q.timer    <= irq.timer;
        irq_q.software <= irq.software;
        irq_q.external <= irq.external;
    end generate gen_irq_direct;

    gen_irq_registered : if registered_irqs generate
    begin

        proc_irq_registers : process (i_clk) is
        begin

            if rising_edge(i_clk) then
                irq_q.timer    <= irq.timer;
                irq_q.software <= irq.software;
                irq_q.external <= irq.external;
            end if;

        end process proc_irq_registers;

    end generate gen_irq_registered;

    gen_interrupts : if work.config_pkg.PRIV_M_INTERRUPTS generate
    begin

        inst_clint : entity work.clint
            generic map (
                tick_cycles => clint_tick_cycles
            )
            port map (
                i_clk          => i_clk,
                i_rst          => i_rst,
                i_data_in      => i_periph.wdata,
                i_address      => i_periph.addr(13 downto 0),
                i_write        => i_periph_we(clint_index),
                o_data_out     => o_clint_rdata,
                o_irq_timer    => irq.timer,
                o_irq_software => irq.software,
                o_mtime        => irq.mtime
            );

        inst_plic : entity work.plic
            generic map (
                n_sources     => plic_n_sources,
                priority_bits => plic_priority_bits,
                addr_width    => plic_addr_width
            )
            port map (
                i_clk      => i_clk,
                i_rst      => i_rst,
                i_sources  => i_sources,
                i_data_in  => i_periph.wdata,
                i_address  => i_periph.addr(plic_addr_width - 1 downto 0),
                i_write    => i_periph_we(plic_index),
                i_read     => i_periph_re(plic_index),
                o_data_out => o_plic_rdata,
                o_meip     => irq.external
            );

    end generate gen_interrupts;

end architecture behaviour;
