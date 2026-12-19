-- =============================================================================
-- Constantes, funções e tipos dos barramentos entre os blocos do SoC
--
-- O pacote guarda o que os blocos do SoC dividem: as linhas padrão do PLIC, os records
-- dos sinais que cruzam blocos, com os valores de um barramento parado, e a tabela de
-- periféricos, que a entidade soc monta dos generics e confere nas asserções. Cada linha
-- da tabela diz se o periférico existe, a janela dele e a fonte do PLIC (zero é sem linha).
--
--   | Record                  | De               | Para              |
--   | soc_periph_req_t        | soc_tile         | interrupções e periféricos |
--   | soc_fetch_req_t e rsp_t | soc_tile         | ponte de busca (soc_memory)  |
--   | soc_mem_req_t e rsp_t   | soc_tile         | soc_memory e chips externos  |
--   | soc_irq_t               | soc_interrupts   | soc_tile                     |
--   | soc_dbg_req_t e rsp_t   | soc_debug        | soc_tile (Debug Module e hart) |
--   | soc_trace_rdata_t       | soc_trace        | periféricos                  |
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;
use work.interconnect_pkg.all;

package soc_pkg is

    -- Linhas padrão do PLIC, os valores dos generics *_irq_id do SoC quando o topo não os passa: os mesmos números
    -- que as listas `interrupts.sources` dos platform.yaml dão a cada periférico.
    -- UART serial pelos pinos.
    constant LINE_UART      : positive := 1;
    -- UART sobre JTAG.
    constant LINE_UART_JTAG : positive := 2;
    -- Chaves SW (GPIO).
    constant LINE_SWITCHES  : positive := 3;
    -- Botões KEY (GPIO).
    constant LINE_KEYS      : positive := 4;
    -- Os temporizadores de uso geral não têm linha padrão: cada um usa a sua de timer_irq_ids (a 5 é a primeira livre).
    -- Controlador de FLASH (só a plataforma de0-cv tem o chip).
    constant LINE_FLASH     : positive := 6;

    -- Base, em KiB, do alias das instruções que a cache de dados entrega ao roteador (0x20000000, bits 31:26 em
    -- "001000").
    constant INSTR_ALIAS_BASE_KIB : natural := 2 ** 19;
    -- Fim exclusivo, em KiB, do alias das instruções (0x40000000), o dobro da base.
    constant INSTR_ALIAS_END_KIB  : natural := 2 * INSTR_ALIAS_BASE_KIB;
    -- O alias cabe no endereço físico (o fim dele pede 30 bits). Num endereço mais estreito as caches e a ponte de
    -- busca o truncam, e os roteadores veem as instruções nos endereços do mapa.
    constant INSTR_ALIAS_FITS     : boolean := ADDR_BITS >= 30;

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

    -- Pedidos do Debug Module ao hart.
    type soc_dbg_req_t is record
        -- Pedido de parada, de nível.
        haltreq      : std_logic;
        -- Pedido de retomada, de nível.
        resumereq    : std_logic;
        -- Pedido de parada logo depois do reset.
        resethaltreq : std_logic;
        -- Reconhece o reset do hart.
        ackhavereset : std_logic;
        -- Há uma instrução oferecida ao hart parado.
        instr_valid  : std_logic;
        -- A instrução oferecida.
        instr        : std_logic_vector(31 downto 0);
        -- Valor de data0 do Debug Module.
        data         : std_logic_vector(31 downto 0);
    end record soc_dbg_req_t;

    -- Respostas do hart ao Debug Module.
    type soc_dbg_rsp_t is record
        -- O hart está parado.
        halted      : std_logic;
        -- O hart está rodando.
        running     : std_logic;
        -- Pulso: a retomada foi atendida.
        resumeack   : std_logic;
        -- O hart passou por um reset não reconhecido.
        havereset   : std_logic;
        -- A instrução é aceita neste ciclo.
        instr_ready : std_logic;
        -- Pulso: a instrução aceita terminou.
        instr_done  : std_logic;
        -- Com instr_done: a instrução terminou em exceção.
        instr_err   : std_logic;
        -- Valor que o hart escreve em data0.
        data        : std_logic_vector(31 downto 0);
        -- Pulso de escrita de data0.
        data_we     : std_logic;
    end record soc_dbg_rsp_t;

    -- Palavra lida de cada componente de trace, zero num componente ausente.
    type soc_trace_rdata_t is record
        -- Codificador.
        encoder : word_st;
        -- Destino em RAM.
        ram     : word_st;
        -- Funil.
        funnel  : word_st;
        -- Destino nos pinos.
        pib     : word_st;
        -- Ponte ATB.
        atb     : word_st;
    end record soc_trace_rdata_t;

    -- Debug Module sem pedidos.
    constant SOC_DBG_REQ_IDLE : soc_dbg_req_t := (
        haltreq => '0', resumereq => '0', resethaltreq => '0', ackhavereset => '0', instr_valid => '0',
        instr => (others => '0'), data => (others => '0')
    );

    -- Componentes de trace ausentes.
    constant SOC_TRACE_RDATA_IDLE : soc_trace_rdata_t := (
        encoder => (others => '0'), ram => (others => '0'), funnel => (others => '0'), pib => (others => '0'),
        atb => (others => '0')
    );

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
    function data_instr_window_kib (mem_l1d : boolean; boot_kib : natural; instr_end_kib : natural) return natural;

    -- Janela, em KiB, que o chip da FLASH atende a partir da base do alias da cache de instruções: instr_end_kib,
    -- limitado ao tamanho do alias para a soma com a base dele caber nos 32 bits de endereço.
    function fetch_instr_window_kib (instr_end_kib : natural) return natural;

    -- O endereço de mapa address é exatamente kib KiB, comparado numa largura que não corta nenhum dos dois.
    function is_kib_address (address : unsigned; kib : natural) return boolean;

    -- Uma linha da tabela de periféricos do SoC.
    type soc_periph_row_t is record
        -- O periférico existe na plataforma.
        present : boolean;
        -- Índice da janela na tabela de janelas do interconector.
        index   : integer;
        -- Fonte do PLIC; zero deixa o periférico sem linha.
        irq_id  : integer;
    end record soc_periph_row_t;

    -- A tabela de periféricos do SoC.
    type soc_periph_table_t is array (natural range <>) of soc_periph_row_t;

    -- Monta a tabela: as linhas de instância única, seguidas de uma por temporizador e uma por periférico externo.
    function soc_periph_table (
        single        : soc_periph_table_t;
        timer_indices : integer_vector;
        timer_irq_ids : integer_vector;
        ext_indices   : integer_vector;
        ext_irq_ids   : integer_vector
    ) return soc_periph_table_t;

    -- Algum periférico da tabela existe.
    function any_present (table : soc_periph_table_t) return boolean;

    -- Cada periférico presente das linhas first a last tem índice dentro da tabela de janelas, que não é o de outro
    -- periférico presente de uma linha anterior.
    function table_indices_valid (
        table        : soc_periph_table_t;
        first        : natural;
        last         : integer;
        periph_count : natural
    ) return boolean;

    -- A fonte do PLIC de cada periférico presente das linhas first a last cabe no PLIC e não é a de outro periférico
    -- presente de uma linha anterior (zero é sem linha e pode repetir).
    function table_lines_valid (
        table     : soc_periph_table_t;
        first     : natural;
        last      : integer;
        n_sources : natural
    ) return boolean;

end package soc_pkg;

package body soc_pkg is

    function data_instr_window_kib (mem_l1d : boolean; boot_kib : natural; instr_end_kib : natural) return natural is
    begin

        return pick(mem_l1d, fetch_instr_window_kib(instr_end_kib), instr_end_kib - boot_kib);

    end function data_instr_window_kib;

    function fetch_instr_window_kib (instr_end_kib : natural) return natural is
    begin

        return pick(instr_end_kib < INSTR_ALIAS_BASE_KIB, instr_end_kib, INSTR_ALIAS_BASE_KIB);

    end function fetch_instr_window_kib;

    function is_kib_address (address : unsigned; kib : natural) return boolean is

        -- Largura da comparação: a do endereço, mais os 31 bits de um natural e os 10 de um KiB.
        constant WIDTH : positive := address'length + 41;

    begin

        return resize(address, WIDTH) = shift_left(resize(to_unsigned(kib, 31), WIDTH), 10);

    end function is_kib_address;

    function soc_periph_table (
        single        : soc_periph_table_t;
        timer_indices : integer_vector;
        timer_irq_ids : integer_vector;
        ext_indices   : integer_vector;
        ext_irq_ids   : integer_vector
    ) return soc_periph_table_t is

        -- Quantidade de temporizadores.
        constant TIMER_N : natural := count_of(timer_indices);
        -- Quantidade de periféricos externos.
        constant EXT_N   : natural := count_of(ext_indices);
        -- Tabela montada linha a linha.
        variable table   : soc_periph_table_t(0 to single'length + TIMER_N + EXT_N - 1);
        -- Próxima linha a preencher.
        variable row     : natural := 0;

    begin

        for i in single'range loop

            table(row) := single(i);
            row        := row + 1;

        end loop;

        for t in 0 to TIMER_N - 1 loop

            table(row) := (true, timer_indices(timer_indices'low + t), 0);

            if t < count_of(timer_irq_ids) then
                table(row).irq_id := timer_irq_ids(timer_irq_ids'low + t);
            end if;

            row := row + 1;

        end loop;

        for e in 0 to EXT_N - 1 loop

            table(row) := (true, ext_indices(ext_indices'low + e), 0);

            if e < count_of(ext_irq_ids) then
                table(row).irq_id := ext_irq_ids(ext_irq_ids'low + e);
            end if;

            row := row + 1;

        end loop;

        return table;

    end function soc_periph_table;

    function any_present (table : soc_periph_table_t) return boolean is
    begin

        for i in table'range loop

            if table(i).present then
                return true;
            end if;

        end loop;

        return false;

    end function any_present;

    function table_indices_valid (
        table        : soc_periph_table_t;
        first        : natural;
        last         : integer;
        periph_count : natural
    ) return boolean is
    begin

        for i in first to last loop

            if table(i).present then
                if table(i).index < 0 or table(i).index >= periph_count then
                    return false;
                end if;

                for j in table'low to i - 1 loop

                    if table(j).present and table(j).index = table(i).index then
                        return false;
                    end if;

                end loop;

            end if;

        end loop;

        return true;

    end function table_indices_valid;

    function table_lines_valid (
        table     : soc_periph_table_t;
        first     : natural;
        last      : integer;
        n_sources : natural
    ) return boolean is
    begin

        for i in first to last loop

            if table(i).present and table(i).irq_id /= 0 then
                if table(i).irq_id < 0 or table(i).irq_id > n_sources then
                    return false;
                end if;

                for j in table'low to i - 1 loop

                    if table(j).present and table(j).irq_id = table(i).irq_id then
                        return false;
                    end if;

                end loop;

            end if;

        end loop;

        return true;

    end function table_lines_valid;

end package body soc_pkg;
