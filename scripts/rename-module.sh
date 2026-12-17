#!/usr/bin/env bash
# Renomeia um módulo do RTL e tudo o que anda junto com ele. Chamado pelo
# `make rename`:
#
#   make rename ram_ctrl ram_controller          mesmo lugar, nome novo
#   make rename ram_ctrl memoria/ram_controller  nome novo em rtl/memoria/
#
# O primeiro argumento é o nome do módulo (o prefixo rtl/, a pasta e a extensão
# .sv são aceitos e ignorados). O segundo é o nome novo; com uma pasta na
# frente, os arquivos vão para essa pasta dentro de rtl/, tb/, formal/ e sva/,
# como no `make new`.
#
# 1. Move os arquivos que existirem: rtl/.../<antigo>.sv, tb/.../<antigo>_tb.sv,
#    formal/.../<antigo>_formal.sv e sva/.../<antigo>_sva.sv. Sem pasta no
#    segundo argumento, cada um fica na pasta em que já estava.
# 2. Troca o identificador em todo o HDL (rtl/, tb/, sva/, formal/, fpga/:
#    .sv, .svh e .v): <antigo>, <antigo>_tb, <antigo>_formal e <antigo>_sva,
#    só como palavra inteira. Assim u_<antigo> e <antigo>_mux ficam como estão.
#
# A troca é textual: se outro módulo tiver um sinal com o mesmo nome do módulo
# antigo, ele também muda. Por isso o script lista quantas trocas fez em cada
# arquivo; confira com `git diff` antes do commit.
#
# Recusa, sem mudar nada: um nome novo que já é usado no HDL (arquivo ou
# identificador), porque os dois virariam um só e a troca não teria volta.

set -euo pipefail

if [ $# -ne 2 ]; then
    echo "Uso: make rename <módulo> <nome_novo>" >&2
    echo "     make rename <módulo> <pasta/.../nome_novo>" >&2
    echo "  ex.: make rename ram_ctrl ram_controller" >&2
    exit 1
fi

fail() {
    echo "rename: $*" >&2
    exit 1
}

old=${1#./}
old=${old#rtl/}
old=${old%.sv}
old=${old##*/}
if ! [[ $old =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    fail "'$1' não é um nome de módulo"
fi

dest=${2#./}
dest=${dest#rtl/}
dest=${dest%.sv}
dest=${dest%/}
new=${dest##*/}
new_dir=
[[ $dest == */* ]] && new_dir=${dest%/*}

# Mesmas regras do `make new` para o nome e a pasta novos.
if [[ $dest == /* || /$dest/ == */../* ]]; then
    fail "$2: use um caminho relativo dentro de rtl/"
fi
if [[ $dest == pkg/* ]]; then
    fail "$2: rtl/pkg/ é só para packages"
fi
if ! [[ $new =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    fail "'$new' não é um nome de módulo válido (letras, dígitos e _, sem começar por dígito)"
fi
if [[ $new == *_tb || $new == *_formal || $new == *_sva ]]; then
    fail "dê o nome sem _tb, _formal ou _sva; esses arquivos são renomeados junto"
fi
if [[ $new == "$old" ]]; then
    fail "o nome novo é igual ao antigo; para só mudar de pasta, use git mv"
fi

# O módulo antigo: exatamente um rtl/**/<antigo>.sv, fora de rtl/pkg/.
mapfile -t found < <(find rtl -name "$old.sv" -not -path 'rtl/pkg/*' 2>/dev/null)
if [ ${#found[@]} -eq 0 ]; then
    fail "não achei rtl/**/$old.sv (rtl/pkg/ fica de fora)"
fi
if [ ${#found[@]} -gt 1 ]; then
    fail "$old.sv aparece em mais de uma pasta: ${found[*]}"
fi

# Todos os arquivos de HDL, onde o identificador será trocado.
mapfile -t hdl < <(find rtl tb sva formal fpga \
    \( -name '*.sv' -o -name '*.svh' -o -name '*.v' \) -type f 2>/dev/null | sort)

# O nome novo não pode existir: nem como arquivo, nem como identificador.
clash=$(find rtl tb sva formal fpga \( -name "$new.sv" -o -name "${new}_tb.sv" \
    -o -name "${new}_formal.sv" -o -name "${new}_sva.sv" \) 2>/dev/null || true)
if [ -n "$clash" ]; then
    echo "rename: já existe um arquivo com o nome novo:" >&2
    echo "$clash" | sed 's/^/  /' >&2
    exit 1
fi
used=$(grep -lwE "$new(_tb|_formal|_sva)?" "${hdl[@]}" /dev/null || true)
if [ -n "$used" ]; then
    echo "rename: '$new' já aparece como identificador nestes arquivos:" >&2
    echo "$used" | sed 's/^/  /' >&2
    echo "  (a troca juntaria os dois nomes num só; escolha outro nome)" >&2
    exit 1
fi

# Planeja as mudanças de lugar antes de mexer em qualquer coisa.
moves=()   # pares "origem destino"
for pair in rtl: tb:_tb formal:_formal sva:_sva; do
    root=${pair%%:*}
    suffix=${pair#*:}
    mapfile -t src < <(find "$root" -name "$old$suffix.sv" 2>/dev/null)
    [ ${#src[@]} -eq 0 ] && continue
    if [ ${#src[@]} -gt 1 ]; then
        fail "$old$suffix.sv aparece em mais de uma pasta: ${src[*]}"
    fi
    if [ -n "$new_dir" ]; then
        dst=$root/$new_dir/$new$suffix.sv
    else
        dst=$(dirname "${src[0]}")/$new$suffix.sv
    fi
    moves+=("${src[0]} $dst")
done

# 1. Move os arquivos.
for m in "${moves[@]}"; do
    src=${m% *}
    dst=${m#* }
    mkdir -p "$(dirname "$dst")"
    mv "$src" "$dst"
    echo "rename: $src -> $dst"
done

# 2. Troca o identificador no HDL (a lista é refeita: os arquivos mudaram de lugar).
mapfile -t hdl < <(find rtl tb sva formal fpga \
    \( -name '*.sv' -o -name '*.svh' -o -name '*.v' \) -type f 2>/dev/null | sort)
mapfile -t touched < <(grep -lwE "$old(_tb|_formal|_sva)?" "${hdl[@]}" /dev/null || true)
for f in "${touched[@]}"; do
    n=$(grep -owE "$old(_tb|_formal|_sva)?" "$f" | wc -l)
    OLD=$old NEW=$new perl -pi -e \
        's/\b\Q$ENV{OLD}\E(_tb|_formal|_sva)?\b/$ENV{NEW}$1/g' "$f"
    echo "rename: $f: $n troca(s)"
done

echo "rename: ok. Confira com git diff e rode: make lint $new && make test $new"
