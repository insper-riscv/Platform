-- =============================================================================
-- Pacote do interconector: a tabela de janelas dos periféricos
--
-- O núcleo não sabe quais periféricos existem. Quem os decodifica é o interconector, com a tabela de
-- janelas que o pacote de mapa da plataforma (<plataforma>_map_pkg) gera do platform.yaml: o periférico i
-- é acertado por um endereço a quando (a and PERIPH_MASKS(i)) = PERIPH_BASES(i). Este pacote traz o tipo
-- das tabelas, o valor padrão delas (oito janelas de 256 MiB, as dos testes dos módulos) e as funções que
-- o interconector, o roteador AXI4 e o banco de periféricos AXI4 compartilham.
--
-- Cada janela é a menor potência de dois que contém os registradores do periférico, com no mínimo 16
-- bytes, e fica alinhada ao próprio tamanho. A máscara de uma janela de w bytes tem zero nos log2(w) bits
-- de baixo e um nos de cima. O tamanho de uma janela (PERIPH_SIZES) é o dos registradores; o resto da
-- janela é o padding.
-- =============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.utils_pkg.all;
use work.config_pkg.all;

package interconnect_pkg is

    -- Tabela de endereços, um por periférico (base, máscara ou tamanho da janela de cada um).
    type addr_array_t is array (natural range <>) of addr_st;

    -- Quantidade de janelas da tabela padrão.
    constant DEFAULT_PERIPH_COUNT : positive := 8;

    -- Marcador de tabela vazia, o valor padrão das tabelas de inteiros de periféricos que podem não ter nenhum
    -- elemento: um único elemento negativo, que count_of conta como zero elementos (o Quartus Lite não elabora um
    -- generic de faixa nula como valor padrão).
    constant NO_INTEGERS : integer_vector(0 to 0) := (0 => -1);

    -- Base da janela slot da tabela padrão: o bit de cima do endereço, com slot nos três seguintes (0x80000000 |
    -- slot << 28 com 32 bits).
    function default_base (
        slot : natural range 0 to DEFAULT_PERIPH_COUNT - 1
    ) return addr_st;

    -- Índice, na tabela bases, da janela do slot padrão: a de base default_base(slot), que é para onde o Tools leva a
    -- janela em outra largura; sem ela, com 32 bits ou mais, a de base 0x80000000 | slot << 28; sem nenhuma, zero.
    function default_window_index (
        bases : addr_array_t;
        slot  : natural range 0 to DEFAULT_PERIPH_COUNT - 1
    ) return natural;

    -- Bases da tabela padrão: default_base de cada slot.
    function default_bases return addr_array_t;

    -- Máscaras da tabela padrão: as quatro posições de cima do endereço, janelas de 2**(ADDR_BITS - 4) bytes.
    function default_masks return addr_array_t;

    -- Tamanhos da tabela padrão: 64 KiB de registradores em cada janela, ou a janela inteira quando ela é menor.
    function default_sizes return addr_array_t;

    -- Primeiro endereço padrão da memória de dados no barramento: 0x40000000, ou um quarto do espaço físico quando ele
    -- não chega lá.
    function default_mem_base return addr_st;

    -- Último endereço padrão dela: um dezesseis avos do valor de default_mem_base acima dele (0x43FFFFFF).
    function default_mem_last return addr_st;

    -- Bits 31:26 de default_mem_base, a marca que a cache de dados põe nos endereços da memória de dados.
    function default_mem_tag return std_logic_vector;

    -- O endereço a acerta a janela de base b e máscara m.
    function window_hit (
        a : addr_st;
        b : addr_st;
        m : addr_st
    ) return boolean;

    -- Número de bits de endereço dentro da janela de máscara m (log2 do tamanho da janela).
    function window_bits (
        m : addr_st
    ) return natural;

    -- O endereço a cai dentro dos registradores da janela de máscara m e tamanho s (não no padding).
    function in_registers (
        a : addr_st;
        m : addr_st;
        s : addr_st
    ) return boolean;

    -- Endereço de ADDR_BITS bits de um valor sem sinal; falha quando o valor não cabe neles.
    function addr_from (
        u : unsigned
    ) return addr_st;

    -- Índice da janela de base b na tabela de bases, ou zero quando nenhuma janela tem essa base.
    function index_of (
        table : addr_array_t;
        b     : addr_st
    ) return natural;

    -- Os elementos de v quando sel é verdadeiro, e nenhum elemento (faixa nula) quando é falso: liga ou desliga
    -- uma tabela de periféricos do mapa (como TIMER_INDICES) com um generic booleano.
    function only_if (
        sel : boolean;
        v   : integer_vector
    ) return integer_vector;

    -- Número de elementos de v, e zero quando v é o marcador NO_INTEGERS (um único elemento negativo) ou está vazio.
    function count_of (
        v : integer_vector
    ) return natural;

    -- O maior entre piso e os elementos de v: o número de fontes do PLIC que cobre a tabela de linhas v.
    function max_of (
        floor : natural;
        v     : integer_vector
    ) return natural;

    -- Último índice de uma tabela de count elementos, e zero quando ela está vazia: o limite superior da faixa de um
    -- índice que existe mesmo sem janela (o Quartus Lite não tem a função maximum).
    function last_index (
        count : natural
    ) return natural;

    -- Tamanho de cada janela de uma tabela de máscaras, em bytes (a janela inteira, sem padding).
    function window_sizes (
        masks : addr_array_t
    ) return addr_array_t;

    -- Todas as janelas são alinhadas, têm máscara contígua e não se sobrepõem duas a duas.
    function windows_valid (
        bases : addr_array_t;
        masks : addr_array_t
    ) return boolean;

end package interconnect_pkg;

package body interconnect_pkg is

    function default_base (
        slot : natural range 0 to DEFAULT_PERIPH_COUNT - 1
    ) return addr_st is

        -- Base devolvida.
        variable base : addr_st := (others => '0');

    begin

        base(ADDR_BITS - 1)                      := '1';
        base(ADDR_BITS - 2 downto ADDR_BITS - 4) := std_logic_vector(to_unsigned(slot, 3));

        return base;

    end function default_base;

    function default_window_index (
        bases : addr_array_t;
        slot  : natural range 0 to DEFAULT_PERIPH_COUNT - 1
    ) return natural is

        -- A base do slot num endereço de 32 bits.
        variable wide : unsigned(31 downto 0) := (others => '0');

    begin

        for i in bases'range loop

            if bases(i) = default_base(slot) then
                return i - bases'low;
            end if;

        end loop;

        if ADDR_BITS < 32 then
            return 0;
        end if;

        wide(31)           := '1';
        wide(30 downto 28) := to_unsigned(slot, 3);

        return index_of(bases, addr_from(wide));

    end function default_window_index;

    function default_bases return addr_array_t is

        -- Tabela devolvida.
        variable table : addr_array_t(0 to DEFAULT_PERIPH_COUNT - 1);

    begin

        for i in table'range loop

            table(i) := default_base(i);

        end loop;

        return table;

    end function default_bases;

    function default_masks return addr_array_t is

        -- Tabela devolvida.
        variable table : addr_array_t(0 to DEFAULT_PERIPH_COUNT - 1);

    begin

        for i in table'range loop

            table(i)                                   := (others => '0');
            table(i)(ADDR_BITS - 1 downto ADDR_BITS - 4) := (others => '1');

        end loop;

        return table;

    end function default_masks;

    function default_sizes return addr_array_t is

        -- Tabela devolvida.
        variable table : addr_array_t(0 to DEFAULT_PERIPH_COUNT - 1);
        -- Bit do tamanho: 16, limitado ao da janela.
        variable bit_i : natural := 16;

    begin

        if ADDR_BITS - 4 < bit_i then
            bit_i := ADDR_BITS - 4;
        end if;

        for i in table'range loop

            table(i)        := (others => '0');
            table(i)(bit_i) := '1';

        end loop;

        return table;

    end function default_sizes;

    function default_mem_base return addr_st is

        -- Base devolvida.
        variable base : addr_st := (others => '0');
        -- Bit da base: 30, ou o segundo de cima num endereço menor.
        variable bit_i : natural := 30;

    begin

        if ADDR_BITS - 2 < bit_i then
            bit_i := ADDR_BITS - 2;
        end if;

        base(bit_i) := '1';

        return base;

    end function default_mem_base;

    function default_mem_last return addr_st is

        -- Último endereço devolvido.
        variable last : addr_st := default_mem_base;
        -- Bits dentro da região: 26, quatro a menos que o bit da base.
        variable bits : natural := 26;

    begin

        if ADDR_BITS - 6 < bits then
            bits := ADDR_BITS - 6;
        end if;

        last(bits - 1 downto 0) := (others => '1');

        return last;

    end function default_mem_last;

    function default_mem_tag return std_logic_vector is

        -- A base em 32 bits, que a alcançam: ela nunca passa do bit 30.
        constant BASE : unsigned(31 downto 0) := resize(unsigned(default_mem_base), 32);

    begin

        return std_logic_vector(BASE(31 downto 26));

    end function default_mem_tag;

    function window_hit (
        a : addr_st;
        b : addr_st;
        m : addr_st
    ) return boolean is
    begin

        return (a and m) = b;

    end function window_hit;

    function window_bits (
        m : addr_st
    ) return natural is

        -- Contagem dos zeros de baixo da máscara.
        variable count : natural := 0;

    begin

        for i in 0 to ADDR_BITS - 1 loop

            if m(i) = '0' then
                count := count + 1;
            else
                exit;
            end if;

        end loop;

        return count;

    end function window_bits;

    function in_registers (
        a : addr_st;
        m : addr_st;
        s : addr_st
    ) return boolean is
    begin

        return unsigned(a and not m) < unsigned(s);

    end function in_registers;

    function addr_from (
        u : unsigned
    ) return addr_st is
    begin

        return std_logic_vector(resize_exact(u, ADDR_BITS));

    end function addr_from;

    function index_of (
        table : addr_array_t;
        b     : addr_st
    ) return natural is
    begin

        for i in table'range loop

            if table(i) = b then
                return i - table'low;
            end if;

        end loop;

        return 0;

    end function index_of;

    function window_sizes (
        masks : addr_array_t
    ) return addr_array_t is

        -- Tabela devolvida.
        variable table : addr_array_t(0 to masks'length - 1);

    begin

        for i in table'range loop

            table(i) := std_logic_vector(unsigned(not masks(masks'low + i)) + 1);

        end loop;

        return table;

    end function window_sizes;

    function windows_valid (
        bases : addr_array_t;
        masks : addr_array_t
    ) return boolean is

        -- A tabela é válida até que uma regra falhe.
        variable ok   : boolean := bases'length = masks'length;
        -- Endereço zero, para comparar.
        constant ZERO : addr_st  := (others => '0');

    begin

        if not ok then
            return false;
        end if;

        for i in 0 to bases'length - 1 loop

            -- A base cabe na janela (os bits de dentro da janela são zero).
            if (bases(bases'low + i) and not masks(masks'low + i)) /= ZERO then
                ok := false;
            end if;

            -- A máscara é contígua: o valor sem os zeros de baixo é só uns até o bit de cima.
            for k in window_bits(masks(masks'low + i)) to ADDR_BITS - 1 loop

                if masks(masks'low + i)(k) = '0' then
                    ok := false;
                end if;

            end loop;

            -- Duas janelas não se sobrepõem: alguma posição que as duas mascaram difere nas bases.
            for j in 0 to i - 1 loop

                if ((bases(bases'low + i) xor bases(bases'low + j)) and masks(masks'low + i) and masks(masks'low + j)) =
                   ZERO then
                    ok := false;
                end if;

            end loop;

        end loop;

        return ok;

    end function windows_valid;

    function only_if (
        sel : boolean;
        v   : integer_vector
    ) return integer_vector is
    begin

        if sel then
            return v;
        end if;

        return v(v'low to v'low - 1);

    end function only_if;

    function last_index (
        count : natural
    ) return natural is
    begin

        if count > 0 then
            return count - 1;
        end if;

        return 0;

    end function last_index;

    function count_of (
        v : integer_vector
    ) return natural is
    begin

        if v'length = 1 and v(v'left) < 0 then
            return 0;
        end if;

        return v'length;

    end function count_of;

    function max_of (
        floor : natural;
        v     : integer_vector
    ) return natural is

        -- Maior valor visto até agora.
        variable best : natural := floor;

    begin

        for i in v'range loop

            if v(i) > best then
                best := v(i);
            end if;

        end loop;

        return best;

    end function max_of;

end package body interconnect_pkg;
