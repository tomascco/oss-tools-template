# Completar com TAB no fish para o Makefile do template HDL: `make test <TAB>`
# lista os testbenches, `make lint <TAB>` os módulos do RTL, `make fpga <TAB>`
# os designs da placa, `make formal <TAB>` os módulos com
# formal/<módulo>_formal.sv.
#
# Para ativar, adicione esta linha ao ~/.config/fish/config.fish:
#   set -p fish_complete_path /caminho/do/repositorio/scripts/completion
#
# O fish passa a carregar este arquivo no lugar do make.fish dele. Dentro de
# um clone do template, os alvos são lidos de rtl/, tb/ e fpga/ diretamente
# (rápido: o make não é executado). Em qualquer outro lugar, o `make` mantém a
# completação que teria sem este arquivo.
#
# O fish só carrega o PRIMEIRO make.fish que acha no $fish_complete_path,
# então outro repositório que faça o mesmo truque esconderia este, ou o
# contrário. Para vários conviverem, este arquivo carrega antes o PRÓXIMO
# make.fish do caminho (o de outro repositório, ou o do próprio fish), guarda
# o listador de alvos dele como recurso e só então põe o seu por cima. Cada
# arquivo da corrente responde no próprio repositório e repassa o resto, como
# a versão do bash (hdl.bash).

# Carregado uma vez só, mesmo que o fish leia este arquivo de novo: senão o
# recurso abaixo acabaria apontando para o próprio listador deste arquivo.
if not set -q __hdl_make_loaded
    set -g __hdl_make_loaded 1

    # O próximo make.fish depois da pasta deste arquivo no $fish_complete_path.
    set -l self_dir (path resolve (path dirname (status current-filename)))
    set -l next_file
    set -l past_self 0
    for dir in $fish_complete_path
        if test $past_self = 1
            if test -f $dir/make.fish
                set next_file $dir/make.fish
                break
            end
        else if test (path resolve $dir) = $self_dir
            set past_self 1
        end
    end

    if set -q next_file[1]
        source $next_file
    else if status get-file completions/make.fish &>/dev/null
        # Completação de make do próprio fish: embutida no binário desde o
        # fish 4, um arquivo em $__fish_data_dir antes disso (achado pelo laço
        # acima, já que essa pasta está no $fish_complete_path).
        status get-file completions/make.fish | source
    end

    # Guarda o listador de alvos anterior com outro nome, para usá-lo fora do
    # template.
    if functions -q __fish_complete_make_targets
        functions -c __fish_complete_make_targets __hdl_fish_make_targets
    end
end

# Mesma regra do Makefile: só contam os arquivos que já declaram um módulo.
# O /dev/null evita que o grep fique lendo o teclado se não vier nenhum arquivo.
function __hdl_declared
    grep -lE '^[[:space:]]*module[[:space:]]' $argv /dev/null 2>/dev/null
end

# Chamada pela completação de make do fish com a linha de comando inteira.
function __fish_complete_make_targets
    if not string match -q '# Makefile do template HDL*' -- (head -n 1 Makefile 2>/dev/null)
        functions -q __hdl_fish_make_targets
        and __hdl_fish_make_targets $argv
        return
    end

    # O último verbo antes da palavra sendo completada decide o que vem depois.
    set -l words (commandline -opc)
    set -l verb
    for word in $words[2..]
        if contains -- $word test waves coverage debug lint synth schematic formal fpga new
            set verb $word
        end
    end

    switch "$verb"
        case test waves coverage debug
            # Como no Makefile: tb/ e suas subpastas; o nome é o do arquivo.
            __hdl_declared (find tb -name '*_tb.sv' 2>/dev/null) |
                string replace -r '^.*/(.*)_tb\.sv$' '$1' |
                string match -v selfcheck_fail | string replace -r '$' \ttestbench
        case lint synth schematic
            # Como no Makefile: rtl/ e suas subpastas; o nome é o do arquivo.
            __hdl_declared (find rtl -name '*.sv' -not -path 'rtl/pkg/*' 2>/dev/null) |
                string replace -r '^.*/(.*)\.sv$' '$1\tmódulo'
        case formal
            # Como no Makefile: formal/ e suas subpastas; o nome é o do módulo.
            __hdl_declared (find formal -name '*_formal.sv' 2>/dev/null) |
                string replace -r '^.*/(.*)_formal\.sv$' '$1\tprova formal'
        case fpga
            __hdl_declared (find fpga -name '*_top.sv' 2>/dev/null) |
                string replace -r '^.*/(.*)_top\.sv$' '$1\tdesign'
        case new
            # Caminho dentro de rtl/: sugere as pastas que já existem.
            find rtl -mindepth 1 -type d -not -path 'rtl/pkg*' 2>/dev/null |
                string replace -r '^rtl/(.*)$' '$1/\tpasta'
        case '*'
            # Manter em sincronia com o `make help`.
            printf '%s\n' \
                help\t'lista os alvos' \
                setup\t'ferramentas, lint e testes' \
                tools\t'instala as ferramentas do tools.lock' \
                tools-prune\t'apaga versões antigas das ferramentas' \
                lint\t'lint do RTL [módulo]' \
                test\t'roda os testbenches [módulo]' \
                selfcheck\t'um assert que falha tem que reprovar' \
                synth\t'verifica a síntese [módulo]' \
                waves\t'roda o teste com ondas e abre o Surfer' \
                coverage\t'relatório dos covergroups [módulo]' \
                schematic\t'esquemático do RTL no navegador [módulo]' \
                formal\t'prova formal (SymbiYosys) [módulo]' \
                debug\t'lint, synth, esquemático, ondas e cobertura [módulo]' \
                fpga\t'gera o bitstream [design]' \
                new\t'esqueleto de módulo e testbench <caminho>' \
                clean\t'apaga build/'
    end
end
