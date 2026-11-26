#!/usr/bin/env bash
# Cria o esqueleto de um módulo novo e do testbench dele. Chamado pelo
# `make new`:
#
#   make new logica/meu_modulo
#
# cria rtl/logica/meu_modulo.sv (módulo meu_modulo),
# tb/logica/meu_modulo_tb.sv (módulo meu_modulo_tb) e
# formal/logica/meu_modulo_formal.sv (módulo meu_modulo_formal). O argumento é
# o caminho do arquivo dentro de rtl/; o prefixo rtl/ e a extensão .sv são
# opcionais, e o nome do módulo é o nome do arquivo. Vários caminhos podem vir
# de uma vez.
#
# O esqueleto do módulo tem só um comentário a preencher e o par
# module/endmodule. O do testbench já instancia o DUT com .* e termina com
# PASS. As ondas não aparecem nele: o Makefile as grava (scripts/tb_dump.sv).
# O do formal já tem o bind; sem nenhuma assertion, o `make formal` reprova
# com "nada foi provado" até alguém escrevê-las.
# Atenção: o Makefile passa a incluir um arquivo em lint, synth, testes e
# formal assim que ele declara um `module`, então todos entram nesses alvos já
# vazios.
#
# Nunca sobrescreve: um arquivo que já existe fica como está. Também recusa
# um nome que já existe em outra pasta de rtl/, tb/ ou formal/, porque a pasta
# não entra no nome usado pelos comandos (`make test meu_modulo`).

set -euo pipefail

if [ $# -eq 0 ]; then
    echo "Uso: make new <pasta/.../nome> [...]" >&2
    echo "  ex.: make new logica/meu_modulo" >&2
    exit 1
fi

status=0

# Escreve o conteúdo da entrada padrão em $1, a menos que ele já exista.
create() {
    local file=$1
    if [ -e "$file" ]; then
        echo "new: $file já existe, não foi alterado"
        cat >/dev/null
        return
    fi
    mkdir -p "$(dirname "$file")"
    cat >"$file"
    echo "new: criado $file"
}

for arg in "$@"; do
    path=${arg#./}
    path=${path#rtl/}
    path=${path%.sv}
    name=${path##*/}

    # Caminhos absolutos ou com .. sairiam de rtl/; rtl/pkg/ é só de packages.
    if [[ $path == /* || /$path/ == */../* ]]; then
        echo "new: $arg: use um caminho relativo dentro de rtl/" >&2
        status=1
        continue
    fi
    if [[ $path == pkg/* ]]; then
        echo "new: $arg: rtl/pkg/ é só para packages" >&2
        status=1
        continue
    fi
    # O nome do arquivo vira o nome do módulo: precisa ser um identificador SV.
    if ! [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        echo "new: $arg: '$name' não é um nome de módulo válido" >&2
        echo "  (letras, dígitos e _, sem começar por dígito)" >&2
        status=1
        continue
    fi
    if [[ $name == *_tb ]]; then
        echo "new: $arg: dê o nome sem _tb; o testbench é criado junto" >&2
        status=1
        continue
    fi

    rtl=rtl/$path.sv
    tb=tb/${path}_tb.sv
    formal=formal/${path}_formal.sv

    # O mesmo nome em outra pasta: o Makefile pararia com erro.
    clash=$(find rtl tb formal \
        \( -name "$name.sv" -o -name "${name}_tb.sv" -o -name "${name}_formal.sv" \) \
        -not -path "$rtl" -not -path "$tb" -not -path "$formal" 2>/dev/null)
    if [ -n "$clash" ]; then
        echo "new: $arg: já existe um arquivo com esse nome em outra pasta:" >&2
        echo "$clash" | sed 's/^/  /' >&2
        status=1
        continue
    fi

    create "$rtl" <<EOF
// $name: <descreva o problema>.
//
// Origem: <de onde veio o exercício>.

module $name (
    // entradas e saídas
);

endmodule
EOF

    create "$tb" <<EOF
// ${name}_tb: testbench do $name.
//
// <descreva o que o testbench verifica>. Modelo: tb/counter_tb.sv.

module ${name}_tb;
    // Declarar as entradas e saídas do DUT (mesmos nomes das portas, para o .*)

    $name dut(.*);

    initial begin
        // Início do testbench

        \$display("PASS");
        \$finish;
    end
endmodule
EOF

    create "$formal" <<EOF
// ${name}_formal: propriedades do $name para \`make formal $name\`.
//
// Modelo: formal/counter_formal.sv (past_ok, assume (rst), assert com \$past
// e cover). Sem |->, |=> nem ##: o read_slang não aceita.

module ${name}_formal (
    // As portas do $name, todas como input (mesmos nomes, para o .* do bind).
    // Sinais internos dele (state, count...) também podem entrar assim.
);

endmodule

bind $name ${name}_formal u_formal (.*);
EOF
done

exit $status
