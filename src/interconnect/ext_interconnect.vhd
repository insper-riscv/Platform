-- =============================================================================
-- Decodificador atrás da porta de dados externa do core
--
-- Todo acesso que o núcleo não atende nas suas memórias diretas chega aqui, e o interconector o envia a um
-- entre dois tipos de escravo, ou o recusa, e devolve ao core o ready, o error e o dado desse escravo:
--
--   memória        o endereço cai na memória de instruções ou na de dados que a plataforma alcança pelo barramento
--                  (instr_on_bus e data_on_bus): a porta passa direto, com os pulsos de leitura e
--                  escrita retidos enquanto outro escravo está selecionado
--   periférico i   (endereço and periph_masks(i)) = periph_bases(i): uma janela de periféricos da
--                  tabela da plataforma, com os bits periph_addr_width+1:2 (janela de 64 KiB com o
--                  valor padrão 14, 4 MiB com 20, o que o PLIC pede) como deslocamento de palavra
--   nenhum         o acesso termina com error ligado ao ready, e o dado lido é zero: o núcleo o
--                  trata como falha de acesso de load ou de store (causas 5 e 7)
--
-- O padding de uma janela (o que passa dos periph_sizes(i) bytes de registradores) é um acesso a lugar
-- nenhum quando strict_periph é verdadeiro; senão lê zero e a escrita não tem efeito.
--
-- Um acesso a periférico leva um ciclo do core: um único pulso de we ou re
-- (mesmo enquanto o core espera outra coisa), com ready em nível até mem_advance,
-- como o contrato do core pede. O dado lido de um load fica em rdata até o próximo load
-- completar, e a escolha de qual escravo o forneceu é registrada quando o load completa, de modo que
-- um load ainda no último estágio vê o seu próprio dado enquanto o acesso seguinte já está na porta.
-- O periférico i responde pelo índice i: p_we e p_re são one-hot com o índice e p_rdata guarda uma
-- palavra por índice, o índice i nos bits XLEN i + XLEN - 1 a XLEN i.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.config_pkg.all;
use work.interconnect_pkg.all;

entity ext_interconnect is
    generic (
        -- Número de janelas de periféricos da tabela (PERIPH_COUNT do pacote de mapa da plataforma); zero é uma
        -- plataforma sem periféricos, e todo endereço fora da memória termina em error.
        periph_count      : natural                    := DEFAULT_PERIPH_COUNT;
        -- Base de cada janela (PERIPH_BASES), alinhada ao tamanho da janela.
        periph_bases      : addr_array_t               := default_bases;
        -- Máscara de cada janela (PERIPH_MASKS): um nos bits que a janela fixa e zero nos de dentro dela.
        periph_masks      : addr_array_t               := default_masks;
        -- Bytes de registradores de cada janela (PERIPH_SIZES); o resto da janela é o padding.
        periph_sizes      : addr_array_t               := default_sizes;
        -- O padding de uma janela termina em error; falso, ele lê zero e a escrita não tem efeito.
        strict_periph     : boolean                    := true;
        -- Largura do deslocamento de palavra entregue ao periférico (14 é a janela de 64 KiB; o PLIC pede 20).
        periph_addr_width : positive range 2 to 30     := 14;
        -- A memória de instruções é alcançada pelo barramento (INSTR_ON_BUS).
        instr_on_bus      : boolean                    := false;
        -- Primeiro endereço da memória de instruções.
        instr_base        : addr_st                     := (others => '0');
        -- Último endereço da memória de instruções, inclusive.
        instr_last        : addr_st                     := (others => '0');
        -- A memória de dados é alcançada pelo barramento (DATA_ON_BUS).
        data_on_bus       : boolean                    := true;
        -- Primeiro endereço da memória de dados.
        data_base         : addr_st                     := std_logic_vector(resize(unsigned'(x"40000000"), ADDR_BITS));
        -- Último endereço da memória de dados, inclusive.
        data_last         : addr_st                     := std_logic_vector(resize(unsigned'(x"43FFFFFF"), ADDR_BITS));
        -- Verdadeiro: a classificação do endereço como memória do barramento vem do pino i_is_mem, decidida pelo núcleo
        -- em EX e registrada, e não da comparação do endereço com as duas memórias; vale o mesmo mapa.
        mem_flag          : boolean                    := false
    );
    port (
        -- Clock do módulo.
        i_clk : in    std_logic;
        -- Reset, ativo em '1'.
        i_rst : in    std_logic;

        -- Endereço do acesso.
        i_addr        : in    addr_st;
        -- Dado de escrita.
        i_wdata       : in    word_st;
        -- Habilita de bytes da escrita, um bit por byte.
        i_byteena     : in    std_logic_vector(3 downto 0);
        -- Pedido de leitura ('1' = lê).
        i_rden        : in    std_logic;
        -- Pedido de escrita ('1' = escreve).
        i_wren        : in    std_logic;
        -- O pipeline avançou neste ciclo, o acesso em andamento pode ser concluído.
        i_mem_advance : in    std_logic;
        -- O acesso cai numa memória do barramento (a de instruções ou a de dados no barramento), registrado pelo
        -- núcleo; só é lido com mem_flag verdadeiro.
        i_is_mem      : in    std_logic := '0';
        -- Acesso concluído, o dado lido é válido ('1').
        o_ready       : out   std_logic;
        -- Acesso concluído sem escravo que o atenda: falha de acesso, válida junto com o ready ('1').
        o_error       : out   std_logic;
        -- Dado lido.
        o_rdata       : out   word_st;

        -- Lado da memória com ready próprio: endereço do acesso.
        o_m_addr    : out   addr_st;
        -- Lado da memória com ready próprio: dado de escrita.
        o_m_wdata   : out   word_st;
        -- Lado da memória com ready próprio: habilita de bytes da escrita.
        o_m_byteena : out   std_logic_vector(3 downto 0);
        -- Lado da memória com ready próprio: pedido de leitura, retido enquanto outro escravo está selecionado.
        o_m_rden    : out   std_logic;
        -- Lado da memória com ready próprio: pedido de escrita, retido enquanto outro escravo está selecionado.
        o_m_wren    : out   std_logic;
        -- Lado da memória com ready próprio: acesso concluído ('1').
        i_m_ready   : in    std_logic;
        -- Lado da memória com ready próprio: dado lido.
        i_m_rdata   : in    word_st;

        -- Janela de periféricos: deslocamento de palavra dentro do periférico.
        o_p_addr    : out   std_logic_vector(periph_addr_width - 1 downto 0);
        -- Janela de periféricos: dado de escrita.
        o_p_wdata   : out   word_st;
        -- Janela de periféricos: habilita de bytes da escrita.
        o_p_byteena : out   std_logic_vector(3 downto 0);
        -- Janela de periféricos: pulso de escrita, um bit por periférico (one-hot com o índice da tabela).
        o_p_we      : out   std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: pulso de leitura, um bit por periférico (one-hot com o índice da tabela).
        o_p_re      : out   std_logic_vector(periph_count - 1 downto 0);
        -- Janela de periféricos: dados lidos, uma palavra por periférico (o do índice i nos bits XLEN i + XLEN - 1 a
        -- XLEN i).
        i_p_rdata   : in    std_logic_vector(periph_count * XLEN - 1 downto 0)
    );
end entity ext_interconnect;

architecture rtl of ext_interconnect is

    -- Estados do decodificador: livre, pedido registrado a caminho do periférico e acesso concluído aguardando o avanço
    -- do pipeline.
    type state_t is (ST_IDLE, ST_SEL, ST_DONE);

    -- Bases da tabela, com a faixa normalizada de zero a periph_count - 1.
    constant BASES : addr_array_t(0 to periph_count - 1) := periph_bases;
    -- Máscaras da tabela, com a faixa normalizada.
    constant MASKS : addr_array_t(0 to periph_count - 1) := periph_masks;
    -- Tamanhos da tabela, com a faixa normalizada.
    constant SIZES : addr_array_t(0 to periph_count - 1) := periph_sizes;

    -- Estado atual do decodificador.
    signal st        : state_t                      := ST_IDLE;
    -- Janela acertada por periférico (zero sem janela acertada).
    signal hit       : std_logic_vector(periph_count - 1 downto 0);
    -- O endereço cai nos registradores de cada janela, e não no padding.
    signal in_reg    : std_logic_vector(periph_count - 1 downto 0);
    -- Alguma janela foi acertada.
    signal any_hit   : std_logic;
    -- Índice da janela acertada.
    signal idx       : natural range 0 to last_index(periph_count);
    -- O endereço acerta um periférico e, com strict_periph, cai nos registradores dele.
    signal is_periph : std_logic;
    -- O endereço cai numa memória alcançada pelo barramento.
    signal is_mem    : std_logic;
    -- O endereço cai numa memória do barramento, pela comparação com as memórias de instruções e de dados.
    signal is_dec    : std_logic;
    -- Há um acesso em andamento.
    signal active    : std_logic;
    -- '1': o último load veio de um periférico (ou terminou em error).
    signal sel_wb    : std_logic                    := '0';
    -- O acesso guardado terminou em error.
    signal err_q     : std_logic                    := '0';
    -- Dado lido do periférico, registrado.
    signal p_rdata_q : word_st                       := (others => '0');
    -- Dado do load aguardando o avanço do pipeline.
    signal pending   : word_st                       := (others => '0');
    -- Pulso de leitura ou escrita do periférico neste ciclo.
    signal pulse     : std_logic;
    -- Janelas acertadas pelo pedido registrado.
    signal hit_q     : std_logic_vector(periph_count - 1 downto 0) := (others => '0');
    -- Registradores de cada janela acertados pelo pedido registrado.
    signal in_reg_q  : std_logic_vector(periph_count - 1 downto 0) := (others => '0');
    -- Deslocamento de palavra do pedido registrado.
    signal p_addr_q  : std_logic_vector(periph_addr_width - 1 downto 0) := (others => '0');
    -- Dado de escrita do pedido registrado.
    signal p_wdata_q : word_st                       := (others => '0');
    -- Habilita de bytes do pedido registrado.
    signal p_be_q    : std_logic_vector(3 downto 0) := (others => '0');
    -- O pedido registrado é de leitura.
    signal p_re_q    : std_logic                    := '0';
    -- O pedido registrado é de escrita.
    signal p_we_q    : std_logic                    := '0';

    -- O endereço a está entre lo e hi, inclusive.
    function in_range (
        a  : addr_st;
        lo : addr_st;
        hi : addr_st
    ) return boolean is
    begin

        return unsigned(a) >= unsigned(lo) and unsigned(a) <= unsigned(hi);

    end function in_range;

begin

    assert windows_valid(BASES, MASKS)
        report "periph_bases e periph_masks: cada janela deve ser alinhada, de máscara contígua e sem sobrepor outra"
        severity failure;

    gen_window_check : for i in 0 to periph_count - 1 generate
    begin

        assert window_bits(MASKS(i)) >= 4
            report "periph_masks: a janela de um periférico tem no mínimo 16 bytes"
            severity failure;

        hit(i)    <= '1' when window_hit(i_addr, BASES(i), MASKS(i)) else '0';
        in_reg(i) <= '1' when in_registers(i_addr, MASKS(i), SIZES(i)) else '0';

    end generate gen_window_check;

    proc_index : process (hit_q) is

        -- Índice da janela acertada, zero sem janela acertada.
        variable v_idx : natural range 0 to last_index(periph_count);
        -- Alguma janela acertada.
        variable v_any : std_logic;

    begin

        v_idx := 0;
        v_any := '0';

        for i in 0 to periph_count - 1 loop

            if hit_q(i) = '1' then
                v_idx := i;
                v_any := '1';
            end if;

        end loop;

        idx     <= v_idx;
        any_hit <= v_any;

    end process proc_index;

    active    <= i_rden or i_wren;
    is_periph <= '1' when any_hit = '1' and (not strict_periph or in_reg_q(idx) = '1') else '0';
    is_dec <= '1' when (instr_on_bus and in_range(i_addr, instr_base, instr_last)) or
                         (data_on_bus and in_range(i_addr, data_base, data_last)) else '0';
    is_mem <= i_is_mem when mem_flag else is_dec;

    -- Com a classificação vinda do núcleo, a simulação confere a cada acesso que ela é a da comparação do endereço.
    gen_flag_check : if mem_flag generate
    begin

        proc_flag_check : process (i_clk) is
        begin

            if rising_edge(i_clk) then
                assert i_rst = '1' or active = '0' or i_is_mem = is_dec
                    report "ext_interconnect: i_is_mem difere da classificação do endereço"
                    severity failure;
            end if;

        end process proc_flag_check;

    end generate gen_flag_check;

    o_m_addr    <= i_addr;
    o_m_wdata   <= i_wdata;
    o_m_byteena <= i_byteena;
    o_m_rden    <= i_rden and is_mem;
    o_m_wren    <= i_wren and is_mem;

    -- O pedido a um periférico sai registrado: a decodificação do endereço termina nos registradores e o periférico
    -- recebe endereço, dado e pulso no ciclo seguinte (um ciclo a mais por acesso a periférico).
    o_p_addr    <= p_addr_q;
    o_p_wdata   <= p_wdata_q;
    o_p_byteena <= p_be_q;

    pulse <= '1' when st = ST_SEL and is_periph = '1' else '0';

    proc_decode : process (pulse, idx, p_re_q, p_we_q) is
    begin

        o_p_we <= (others => '0');
        o_p_re <= (others => '0');

        if pulse = '1' then
            o_p_we(idx) <= p_we_q;
            o_p_re(idx) <= p_re_q;
        end if;

    end process proc_decode;

    o_ready <= i_m_ready when is_mem = '1' else
               '1' when st = ST_DONE else
               '0';
    o_error <= '1' when st = ST_DONE and err_q = '1' else '0';
    o_rdata <= p_rdata_q when sel_wb = '1' else i_m_rdata;

    proc_registers : process (i_clk) is
    begin

        if rising_edge(i_clk) then
            if i_rst = '1' then
                st        <= ST_IDLE;
                sel_wb    <= '0';
                err_q     <= '0';
                p_rdata_q <= (others => '0');
                pending   <= (others => '0');
            else

                case st is

                    when ST_IDLE =>

                        -- o pedido é registrado inteiro a cada ciclo livre; só o estado depende dele
                        hit_q     <= hit;
                        in_reg_q  <= in_reg;
                        p_addr_q  <= i_addr(periph_addr_width + 1 downto 2);
                        p_wdata_q <= i_wdata;
                        p_be_q    <= i_byteena;
                        p_re_q    <= i_rden;
                        p_we_q    <= i_wren;
                        if is_mem = '0' and active = '1' then
                            st <= ST_SEL;
                        end if;

                    when ST_SEL =>

                        if is_periph = '1' then
                            pending <= i_p_rdata(XLEN * idx + XLEN - 1 downto XLEN * idx);
                            err_q   <= '0';
                        else
                            pending <= (others => '0');
                            err_q   <= '1';
                        end if;
                        st <= ST_DONE;

                    when ST_DONE =>

                        if i_mem_advance = '1' then
                            if i_rden = '1' then
                                p_rdata_q <= pending;
                                sel_wb    <= '1';
                            end if;
                            err_q <= '0';
                            st    <= ST_IDLE;
                        end if;

                end case;

                -- um acesso à memória que completa devolve o dado à memória
                if is_mem = '1' and i_rden = '1' and i_m_ready = '1' and i_mem_advance = '1' then
                    sel_wb <= '0';
                end if;
            end if;
        end if;

    end process proc_registers;

end architecture rtl;
