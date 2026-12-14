-- =============================================================================
-- Constantes, funções e tipos dos barramentos entre os blocos do SoC
--
-- O pacote guarda o que os blocos do SoC dividem: as linhas fixas do PLIC, os records
-- dos sinais que cruzam blocos, com os valores de um barramento parado, e as funções
-- que a validação dos generics usa nas asserções da entidade soc.
--
--   | Record                  | De               | Para              |
--   | soc_periph_req_t        | soc_tile         | interrupções e periféricos |
--   | soc_fetch_req_t e rsp_t | soc_tile         | ponte de busca (soc_memory)  |
--   | soc_mem_req_t e rsp_t   | soc_tile         | soc_memory e chips externos  |
--   | soc_irq_t               | soc_interrupts   | soc_tile                     |
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.interconnect_pkg.all;

package soc_pkg is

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

    -- Base, em KiB, do alias das instruções que a cache de dados entrega ao roteador (0x20000000, bits 31:26 em
    -- "001000").
    constant INSTR_ALIAS_BASE_KIB : natural := 2 ** 19;
    -- Fim exclusivo, em KiB, do alias das instruções (0x40000000), o dobro da base.
    constant INSTR_ALIAS_END_KIB  : natural := 2 * INSTR_ALIAS_BASE_KIB;

    -- Largura do endereço de palavra do record da janela de periféricos, o teto de plic_addr_width.
    constant SOC_PERIPH_ADDR_MAX : positive := 26;

    -- Pedido a uma memória pelo lado do barramento: o mesmo formato para a cache, os roteadores e os chips.
    type soc_mem_req_t is record
        -- Endereço de byte do acesso.
        addr    : addr_st;
        -- Dado de escrita.
        wdata   : word_st;
        -- Habilitação de bytes da escrita.
        byteena : std_logic_vector(3 downto 0);
        -- Habilitação de leitura ('1' = lê).
        rden    : std_logic;
        -- Habilitação de escrita ('1' = escreve).
        wren    : std_logic;
        -- Pedido de linha inteira de cache ('1' = acesso em linha).
        line    : std_logic;
        -- Avanço para a próxima palavra da linha ('1' = avança).
        advance : std_logic;
        -- Linha a escrever, barramento largo de 96 bits.
        wdata_x : std_logic_vector(3 * XLEN - 1 downto 0);
    end record soc_mem_req_t;

    -- Resposta de uma memória a um soc_mem_req_t.
    type soc_mem_rsp_t is record
        -- Acesso concluído ('1' = pronto).
        ready   : std_logic;
        -- Palavra lida.
        rdata   : word_st;
        -- Linha lida, barramento largo de 96 bits.
        rdata_x : std_logic_vector(3 * XLEN - 1 downto 0);
    end record soc_mem_rsp_t;

    -- Busca de instrução do núcleo para a ponte de busca.
    type soc_fetch_req_t is record
        -- Endereço de byte do PC atual.
        addr  : addr_st;
        -- Seleciona a região de instruções ('1' = selecionada).
        sel   : std_logic;
        -- Invalidação pelo FENCE.I ('1' = invalida).
        inval : std_logic;
    end record soc_fetch_req_t;

    -- Resposta da ponte de busca ao núcleo.
    type soc_fetch_rsp_t is record
        -- Palavra de instrução.
        data  : word_st;
        -- Palavra pronta ('1' = pronta).
        ready : std_logic;
        -- Pulso de falha, evento do Zihpm.
        miss  : std_logic;
    end record soc_fetch_rsp_t;

    -- Parte de largura fixa do pedido à janela de periféricos; os pulsos de escrita e de leitura e os dados lidos
    -- têm a largura de periph_count e seguem em vetores à parte.
    type soc_periph_req_t is record
        -- Deslocamento de palavra dentro do periférico (os bits acima de plic_addr_width ficam em zero).
        addr    : std_logic_vector(SOC_PERIPH_ADDR_MAX - 1 downto 0);
        -- Dado de escrita.
        wdata   : word_st;
        -- Habilitação de bytes da escrita.
        byteena : std_logic_vector(3 downto 0);
    end record soc_periph_req_t;

    -- Interrupções de máquina de um hart, com o mtime que o CSR time espelha.
    type soc_irq_t is record
        -- Interrupção de software de máquina (MSIP).
        software : std_logic;
        -- Interrupção de timer de máquina (MTIP).
        timer    : std_logic;
        -- Interrupção externa de máquina (MEIP).
        external : std_logic;
        -- mtime do CLINT (zero sem CLINT).
        mtime    : std_logic_vector(63 downto 0);
    end record soc_irq_t;

    -- Pedido parado: tudo em zero.
    constant SOC_MEM_REQ_IDLE : soc_mem_req_t := (
        addr => (others => '0'), wdata => (others => '0'), byteena => (others => '0'), rden => '0', wren => '0',
        line => '0', advance => '0', wdata_x => (others => '0')
    );

    -- Resposta parada: nada pronto, dados em zero.
    constant SOC_MEM_RSP_IDLE : soc_mem_rsp_t := (ready => '0', rdata => (others => '0'), rdata_x => (others => '0'));

    -- Resposta da busca sem ponte nem cache: pronta, com a palavra em zero.
    constant SOC_FETCH_RSP_IDLE : soc_fetch_rsp_t := (data => (others => '0'), ready => '1', miss => '0');

    -- Pedido parado à janela de periféricos.
    constant SOC_PERIPH_REQ_IDLE : soc_periph_req_t := (
        addr => (others => '0'), wdata => (others => '0'), byteena => (others => '0')
    );

    -- Sem interrupções: linhas e mtime em zero.
    constant SOC_IRQ_IDLE : soc_irq_t := (software => '0', timer => '0', external => '0', mtime => (others => '0'));

    -- Janela, em KiB, que o chip da FLASH atende a partir da base que o roteador dos dados vê: da base da região até o
    -- fim da memória de instruções. Com a cache de dados o endereço chega no alias e conserva os bits baixos, então a
    -- janela conta desde o começo do alias; sem ela conta desde a BOOT_MEMORY.
    function data_instr_window_kib (mem_l1d : boolean; boot_kib : natural; rom_end_kib : natural) return natural;

    -- Janela, em KiB, que o chip da FLASH atende a partir da base do alias da cache de instruções: rom_end_kib,
    -- limitado ao tamanho do alias para a soma com a base dele caber nos 32 bits de endereço.
    function fetch_instr_window_kib (rom_end_kib : natural) return natural;

    -- Os periféricos presentes têm índice dentro da tabela e dois deles não dividem o mesmo índice.
    function indices_valid (present : boolean_vector; indices : integer_vector; periph_count : natural) return boolean;

    -- Cada temporizador tem índice dentro da tabela, que não é o de outro periférico nem o de outro temporizador.
    function timer_indices_valid (
        present       : boolean_vector;
        indices       : integer_vector;
        timer_indices : integer_vector;
        periph_count  : natural
    ) return boolean;

    -- As linhas do PLIC dos temporizadores: cada uma cabe no PLIC, não é linha fixa de outro periférico e não repete
    -- (zero deixa o temporizador sem linha).
    function timer_lines_valid (timer_irq_ids : integer_vector; n_sources : natural) return boolean;

    -- Cada periférico externo tem índice dentro da tabela, que não é o de outro periférico, o de um temporizador nem o
    -- de outro periférico externo.
    function ext_indices_valid (
        present       : boolean_vector;
        indices       : integer_vector;
        timer_indices : integer_vector;
        ext_indices   : integer_vector;
        periph_count  : natural
    ) return boolean;

    -- As linhas do PLIC dos periféricos externos: cada uma cabe no PLIC, não é linha fixa de outro periférico, não é a
    -- de um temporizador e não repete (zero deixa o periférico sem linha).
    function ext_lines_valid (
        ext_irq_ids   : integer_vector;
        timer_irq_ids : integer_vector;
        n_sources     : natural
    ) return boolean;

end package soc_pkg;

package body soc_pkg is

    function data_instr_window_kib (mem_l1d : boolean; boot_kib : natural; rom_end_kib : natural) return natural is
    begin

        return pick(mem_l1d, fetch_instr_window_kib(rom_end_kib), rom_end_kib - boot_kib);

    end function data_instr_window_kib;

    function fetch_instr_window_kib (rom_end_kib : natural) return natural is
    begin

        return pick(rom_end_kib < INSTR_ALIAS_BASE_KIB, rom_end_kib, INSTR_ALIAS_BASE_KIB);

    end function fetch_instr_window_kib;

    function indices_valid (present : boolean_vector; indices : integer_vector; periph_count : natural) return boolean is
    begin

        for i in present'range loop

            if present(i) and indices(i) >= periph_count then
                return false;
            end if;

            for j in 0 to i - 1 loop

                if present(i) and present(j) and indices(i) = indices(j) then
                    return false;
                end if;

            end loop;

        end loop;

        return true;

    end function indices_valid;

    function timer_indices_valid (
        present       : boolean_vector;
        indices       : integer_vector;
        timer_indices : integer_vector;
        periph_count  : natural
    ) return boolean is
    begin

        for t in timer_indices'low to timer_indices'low + count_of(timer_indices) - 1 loop

            if timer_indices(t) < 0 or timer_indices(t) >= periph_count then
                return false;
            end if;

            for i in present'range loop

                if present(i) and indices(i) = timer_indices(t) then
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

    function timer_lines_valid (timer_irq_ids : integer_vector; n_sources : natural) return boolean is
    begin

        for t in timer_irq_ids'low to timer_irq_ids'low + count_of(timer_irq_ids) - 1 loop

            if timer_irq_ids(t) < 0 or timer_irq_ids(t) > n_sources then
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

    function ext_indices_valid (
        present       : boolean_vector;
        indices       : integer_vector;
        timer_indices : integer_vector;
        ext_indices   : integer_vector;
        periph_count  : natural
    ) return boolean is
    begin

        for e in ext_indices'low to ext_indices'low + count_of(ext_indices) - 1 loop

            if ext_indices(e) < 0 or ext_indices(e) >= periph_count then
                return false;
            end if;

            for i in present'range loop

                if present(i) and indices(i) = ext_indices(e) then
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

    function ext_lines_valid (
        ext_irq_ids   : integer_vector;
        timer_irq_ids : integer_vector;
        n_sources     : natural
    ) return boolean is
    begin

        for e in ext_irq_ids'low to ext_irq_ids'low + count_of(ext_irq_ids) - 1 loop

            if ext_irq_ids(e) < 0 or ext_irq_ids(e) > n_sources then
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

end package body soc_pkg;
