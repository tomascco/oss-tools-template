# Completar com TAB no bash para o Makefile do template HDL: `make test <TAB>`
# lista os testbenches, `make lint <TAB>` os módulos do RTL, `make fpga <TAB>`
# os designs da placa, `make formal <TAB>` os módulos com
# formal/<módulo>_formal.sv.
#
# Para ativar, adicione esta linha ao ~/.bashrc (depois do bash-completion):
#   source /caminho/do/repositorio/scripts/completion/hdl.bash
#
# Dentro de um clone do template, completa alvos e nomes de módulos lendo
# rtl/, tb/ e fpga/ diretamente (rápido: o make não é executado). Em qualquer
# outro lugar, o `make` mantém a completação de sempre do bash-completion.

# Mesma regra do Makefile: só contam os arquivos que já declaram um módulo.
# O /dev/null evita que o grep fique lendo o teclado se não vier nenhum arquivo.
_hdl_declared() {
    grep -lE '^[[:space:]]*module[[:space:]]' "$@" /dev/null 2>/dev/null
}

_hdl_make() {
    local cur=${COMP_WORDS[COMP_CWORD]}
    local prev=${COMP_WORDS[COMP_CWORD-1]}

    # Opções (-j) e variáveis (SEED=2) vão para a completação normal do make.
    if [[ $cur == -* || $cur == *=* || $prev == = ]] ||
        ! head -n 1 Makefile 2>/dev/null | grep -q '^# Makefile do template HDL'; then
        [[ -n $_hdl_make_orig ]] && "$_hdl_make_orig" "$@"
        return
    fi

    # O último verbo da linha decide o que vem depois.
    local word verb=
    local after=0
    for word in "${COMP_WORDS[@]:1:COMP_CWORD-1}"; do
        case $word in test | xcelium | waves | coverage | debug | lint | synth | schematic | formal | mutation | fpga | new | rename) verb=$word after=-1 ;; esac
        after=$((after + 1))
    done

    local candidates f
    case $verb in
    test | xcelium | waves | coverage | debug | mutation)
        # Como no Makefile: tb/ e suas subpastas; o nome é o do arquivo.
        for f in $(_hdl_declared $(find tb -name '*_tb.sv' 2>/dev/null)); do
            f=${f##*/}
            f=${f%_tb.sv}
            [[ $f != selfcheck_fail ]] && candidates+=" $f"
        done
        ;;
    lint | synth | schematic)
        # Como no Makefile: rtl/ e suas subpastas; o nome é o do arquivo.
        for f in $(_hdl_declared $(find rtl -name '*.sv' -not -path 'rtl/pkg/*' 2>/dev/null)); do
            f=${f##*/}
            candidates+=" ${f%.sv}"
        done
        ;;
    formal)
        # Como no Makefile: formal/ e suas subpastas; o nome é o do módulo.
        for f in $(_hdl_declared $(find formal -name '*_formal.sv' 2>/dev/null)); do
            f=${f##*/}
            candidates+=" ${f%_formal.sv}"
        done
        ;;
    fpga)
        for f in $(_hdl_declared $(find fpga -name '*_top.sv' 2>/dev/null)); do
            f=${f##*/}
            candidates+=" ${f%_top.sv}"
        done
        ;;
    rename)
        # Primeiro o módulo antigo (como no lint); depois o nome novo, que pode
        # vir com uma pasta de rtl/ na frente (como no new).
        if [[ $after -eq 0 ]]; then
            for f in $(_hdl_declared $(find rtl -name '*.sv' -not -path 'rtl/pkg/*' 2>/dev/null)); do
                f=${f##*/}
                candidates+=" ${f%.sv}"
            done
        elif [[ $after -eq 1 ]]; then
            for f in $(find rtl -mindepth 1 -type d -not -path 'rtl/pkg*' 2>/dev/null); do
                candidates+=" ${f#rtl/}/"
            done
            compopt -o nospace 2>/dev/null
        fi
        ;;
    new)
        # Caminho dentro de rtl/: sugere as pastas que já existem, sem espaço
        # depois, para o nome do arquivo vir em seguida.
        for f in $(find rtl -mindepth 1 -type d -not -path 'rtl/pkg*' 2>/dev/null); do
            candidates+=" ${f#rtl/}/"
        done
        compopt -o nospace 2>/dev/null
        ;;
    *)
        # Manter em sincronia com o `make help`.
        candidates="help setup tools tools-prune lint test xcelium selfcheck synth waves coverage schematic formal mutation debug fpga new rename clean"
        ;;
    esac

    COMPREPLY=($(compgen -W "$candidates" -- "$cur"))
}

# Carrega agora a completação de make do próprio bash-completion (normalmente
# ela só carrega no primeiro uso), para o _hdl_make poder recorrer a ela fora
# deste repositório. Se outro script já registrou uma completação de make (por
# exemplo, a de outro repositório), ela é mantida e vira a de recurso: carregar
# a do bash-completion por cima a apagaria.
if ! complete -p make &>/dev/null; then
    _comp_load make 2>/dev/null || __load_completion make 2>/dev/null
fi
_hdl_spec=$(complete -p make 2>/dev/null)
if [[ $_hdl_spec =~ -F\ ([^ ]+) && ${BASH_REMATCH[1]} != _hdl_make ]]; then
    _hdl_make_orig=${BASH_REMATCH[1]}
fi
unset _hdl_spec
complete -F _hdl_make make
