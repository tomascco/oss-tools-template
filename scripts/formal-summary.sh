#!/usr/bin/env bash
# Imprime o resultado de um `make formal`: o veredito das tarefas prove e
# cover do SymbiYosys, com as assertions que falharam e os covers que não
# foram alcançados. Lê as pastas que o sby escreve no diretório atual
# (build/<módulo>-formal/).
#
#   scripts/formal-summary.sh <módulo> <depth>
#
# Quando a prova falha, copia o contraexemplo para <módulo>.vcd, que o make
# abre no visualizador de ondas. Sai com código 1 se alguma tarefa não passou
# ou se o design não tem nenhuma assertion.

set -uo pipefail

top=$1
depth=$2
trace=
rc=0

# As assertions que falharam na prova. O sby escreve os caminhos relativos à
# pasta da tarefa (../../../../rtl/x.sv).
# Quatro níveis acima dela é a raiz do repositório, então basta tirar os ../.
failed_asserts() {
    grep -E '\] summary: +failed assertion' "${top}_prove/logfile.txt" 2>/dev/null |
        sed -E 's/.*failed assertion +/    /; s#(\.\./)+##g; s/\\//g' |
        # O sby às vezes repete a mesma assertion no resumo; mostra cada uma uma vez.
        awk '!seen[$0]++'
}

# O `status` de cada tarefa começa com PASS, FAIL, UNKNOWN ou ERROR.
status_of() {
    local status
    read -r status _ <"${top}_$1/status" 2>/dev/null || status=ERROR
    echo "$status"
}

# Quantas assertions e covers o Yosys achou no design. O modelo SMT que o sby
# gera tem uma linha de comentário por assertion (e por cover), com o nome.
# Contar no modelo, e não no .sv, ignora comentários e blocos que não entraram.
count() {
    grep -c "; yosys-smt2-$1 " "${top}_$2/model/design_smt2.smt2" 2>/dev/null
}
asserts=$(count assert prove)
covers=$(count cover cover)

# Sem nenhuma assertion a prova passa sempre, sem ter provado nada (é o caso
# do esqueleto que o `make new` cria). Isso conta como falha, para não
# aparecer um "ok" enganoso.
prove_status=$(status_of prove)
if [ "$prove_status" = PASS ] && [ "${asserts:-0}" = 0 ]; then
    prove_status=EMPTY
fi

case $prove_status in
PASS)
    echo "  prove: ok, $asserts assertion(s) (k-indução: valem em qualquer ciclo)"
    ;;
EMPTY)
    echo "  prove: FALHOU: nenhuma assertion, nada foi provado"
    echo "    escreva as propriedades em formal/.../${top}_formal.sv"
    echo "    (modelo: formal/counter_formal.sv)"
    rc=1
    ;;
FAIL)
    echo "  prove: FALHOU: uma assertion é violada a partir do reset"
    failed_asserts
    trace=${top}_prove/engine_0/trace.vcd
    rc=1
    ;;
UNKNOWN)
    echo "  prove: INCONCLUSIVO: nenhuma falha nos $depth ciclos depois do reset,"
    echo "         mas a indução não fechou com DEPTH=$depth"
    failed_asserts
    echo "    o contraexemplo da indução pode começar num estado que o circuito nunca"
    echo "    alcança a partir do reset; aumente DEPTH ou acrescente asserts que"
    echo "    descartem esse estado"
    trace=${top}_prove/engine_0/trace_induct.vcd
    rc=1
    ;;
*)
    echo "  prove: ERRO (log em build/$top-formal/sby.log)"
    rc=1
    ;;
esac

case $(status_of cover) in
PASS)
    if [ "${covers:-0}" = 0 ]; then
        echo "  cover: nenhum cover"
    else
        echo "  cover: ok, $covers alcançado(s) (traces em build/$top-formal/${top}_cover/engine_0/)"
    fi
    ;;
FAIL)
    echo "  cover: FALHOU: cover não alcançado em $depth ciclos"
    # Os não alcançados vêm listados, um por linha, depois deste título.
    awk '/summary: unreached cover statements:/ { on = 1; next }
         on && /summary:   / { sub(/.*summary: +/, "    "); print; next }
         { on = 0 }' "${top}_cover/logfile.txt" 2>/dev/null | sed -E 's#(\.\./)+##g; s/\\//g'
    rc=1
    ;;
*)
    echo "  cover: ERRO (log em build/$top-formal/sby.log)"
    rc=1
    ;;
esac

# Um erro de elaboração aparece igual nas duas tarefas; mostramos uma vez.
if grep -q ': ERROR' sby.log; then
    grep -E 'base: .*ERROR' sby.log |
        grep -v -e 'Design elaboration failed' -e 'task failed' |
        sed -E 's/.*base: /    /; s#(\.\./)+##g' | sort -u
    if grep -q 'unsupported SVA feature' sby.log; then
        echo "    o read_slang não aceita |->, |=>, ##N nem disable iff; use asserts"
        echo "    imediatos num always_ff, com \$past (modelo: formal/counter_formal.sv)"
    fi
fi

if [ -n "$trace" ] && [ -f "$trace" ]; then
    cp "$trace" "$top.vcd"
    echo "  contraexemplo em build/$top-formal/$top.vcd"
fi

exit $rc
