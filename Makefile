# Makefile do template HDL. `make help` lista os alvos.
#
# Todos os caminhos são relativos à raiz do repositório: rode o make daqui.

# ---------------------------------------------------------------------------
# Ferramentas
# ---------------------------------------------------------------------------

# tools.lock tem linhas CHAVE=valor, que o make lê como variáveis.
include tools.lock

# A OSS CAD Suite fica dentro do repositório, em .tools/ (ignorado pelo git).
TOOLS_ROOT ?= $(CURDIR)/.tools
TOOLS_DIR ?= $(TOOLS_ROOT)/oss-cad-suite-$(OSS_CAD_SUITE_DATE)

# O ossschem (esquemático do RTL) também fica em .tools/, instalado pelo
# `make tools` com a versão do tools.lock.
OSSSCHEM_DIR ?= $(TOOLS_ROOT)/ossschem-$(OSSSCHEM_VERSION)

# Só o bin/ da OSS CAD Suite e o do ossschem vão para o PATH (o script
# `environment` da OSS CAD Suite não é usado). Assim tudo funciona sem ativar
# nada, em qualquer shell.
export PATH := $(TOOLS_DIR)/bin:$(OSSSCHEM_DIR)/bin:$(PATH)
export TOOLS_ROOT

# O executável `verilator` é um script Perl que precisa do módulo FindBin. O
# RHEL/Rocky 9 o distribui num pacote separado (perl-FindBin), que costuma
# faltar em máquinas sem root. Nesse caso usamos o substituto de scripts/perl5/.
ifeq ($(shell perl -MFindBin -e1 2>/dev/null && echo ok),)
  export PERL5LIB := $(CURDIR)/scripts/perl5$(if $(PERL5LIB),:$(PERL5LIB))
endif

# Compilador C++ usado pelo Verilator. Para trocar:
#   CXX=/opt/rh/gcc-toolset-12/root/usr/bin/g++ make test
CXX ?= g++

# Seed dos testes aleatórios. Sem SEED, cada `make` sorteia uma seed nova,
# para os testes explorarem casos diferentes a cada rodada em vez de repetir
# sempre a mesma sequência. A seed é impressa antes de cada teste; para
# reproduzir uma falha: SEED=<seed> make test <módulo>.
# O Verilator aceita de 1 a 2^31-1 (0 significaria "sorteie você", mas aí ele
# não imprime qual escolheu), por isso o sorteio fica nesse intervalo.
# O := faz o sorteio uma vez só, então todos os testes do mesmo make usam a
# mesma seed.
ifeq ($(SEED),)
  SEED := $(shell od -An -N4 -tu4 /dev/urandom | awk '{ print $$1 % 2147483647 + 1 }')
  SEED_INFO := $(SEED) (sorteada; SEED=N para fixar)
else
  SEED_INFO := $(SEED)
endif

# Os comandos das ferramentas (verilator, yosys) são longos e escondem a saída
# que importa, então não são mostrados. Para vê-los: V=1 make test counter
ifeq ($(V),1)
  Q :=
else
  Q := @
endif

# Visualizador de ondas que o `make waves` e o `make debug` abrem ao fim da
# simulação. O Surfer vem com a OSS CAD Suite. VIEWER=gtkwave também funciona.
# VIEWER= (vazio) não abre nada: só escreve o .fst e o esquemático.
# O esquemático (make schematic, make debug) abre no navegador padrão
# (xdg-open), ou no da variável de ambiente BROWSER, se definida.
VIEWER ?= surfer

# O read_slang (sv-elab) vem embutido no Yosys 0.67 ou mais novo; antes disso
# é um plugin carregado com `yosys -m slang`. Detectamos qual é o caso aqui.
# Nunca caímos para `read_verilog -sv`: sem sv-elab, lint e synth falham.
YOSYS := $(TOOLS_DIR)/bin/yosys
SLANG_HELP_OK = $(shell $(YOSYS) $(1) -p 'help read_slang' 2>/dev/null | grep '^ *read_slang \[')
ifneq ($(wildcard $(YOSYS)),)
  ifneq ($(call SLANG_HELP_OK),)
    SLANG_MODE := builtin
    SLANG_LOAD :=
  else ifneq ($(call SLANG_HELP_OK,-m slang),)
    SLANG_MODE := plugin
    SLANG_LOAD := -m slang
  else
    SLANG_MODE := missing
  endif
endif

# Vivado: só o `make fpga` usa (place & route e bitstream). Não vem da OSS CAD
# Suite; procuramos no PATH e nos lugares de instalação mais comuns. Para
# outro lugar: make fpga VIVADO=/caminho/para/Vivado/<versão>/bin/vivado
VIVADO ?= $(or $(shell command -v vivado 2>/dev/null),$(lastword $(sort $(wildcard \
    /tools/Xilinx/Vivado/*/bin/vivado /tools/Xilinx/*/Vivado/bin/vivado \
    /opt/Xilinx/Vivado/*/bin/vivado /opt/Xilinx/*/Vivado/bin/vivado \
    /tools/installs/Xilinx/Vivado/*/bin/vivado))))

# Xcelium (Cadence): só o `make xcelium` usa, como segundo simulador. Não vem
# da OSS CAD Suite e não está no CI; o xrun precisa estar no PATH. Para outro:
#   make xcelium counter XRUN=/caminho/para/xrun
XRUN ?= xrun

# ---------------------------------------------------------------------------
# Descoberta de arquivos
# ---------------------------------------------------------------------------

# Lista só os arquivos que já declaram um `module` ou `package`. Arquivos
# ainda vazios (ou só com `// TODO`) ficam de fora de todos os alvos; assim
# que o autor escreve a assinatura do módulo, ele entra sozinho em lint, synth
# e testes.
declares = $(shell grep -lE '^[[:space:]]*(module|package)[[:space:]]' $(1) /dev/null)

# Os .sv da pasta $(1) com nome no padrão $(2), descendo nas subpastas: rtl/,
# tb/, sva/ e fpga/ podem ser organizadas em pastas por projeto
# (rtl/cpu/cpu_core.sv). $(3) são condições extras para o find. O sort
# deixa a ordem igual em qualquer máquina (o find não garante ordem).
find_sv = $(call declares,$(sort $(shell find $(1) -name '$(2)' $(3) 2>/dev/null)))

# A pasta não entra no nome usado pelos comandos (`make test cpu_core`),
# então o mesmo nome de arquivo em duas pastas seriam dois módulos com o mesmo
# nome. O Makefile para aqui, com uma mensagem mais clara que a do Verilator.
dup_names = $(shell printf '%s\n' $(notdir $(1)) | sort | uniq -d)
check_unique = $(foreach n,$(call dup_names,$(1)),\
    $(error $(n) existe em mais de uma pasta: $(filter %/$(n),$(1))))

# O arquivo de $(2) (nome completo, ex.: counter_tb.sv) na lista $(1). A barra
# antes do nome evita que counter_tb.sv pegue tb/upcounter_tb.sv.
src_of = $(filter %/$(2),$(1))

# Pacotes primeiro: os módulos dependem deles. rtl/pkg/ fica fora da busca dos
# módulos para não entrar duas vezes.
PKG_SRCS := $(call find_sv,rtl/pkg,*.sv)
MOD_SRCS := $(call find_sv,rtl,*.sv,-not -path 'rtl/pkg/*')
RTL_SRCS := $(PKG_SRCS) $(MOD_SRCS)
$(call check_unique,$(PKG_SRCS) $(MOD_SRCS))

# Modelos em Verilog puro (.v) em rtl/, como os de células de memória que vêm
# de bibliotecas de ASIC. Só o `make xcelium` os lê: eles usam
# construções de simulação (bufif1, `celldefine) que ficam fora das regras do
# RTL e do fluxo Verilator/Yosys.
V_SRCS := $(call declares,$(sort $(shell find rtl -name '*.v' 2>/dev/null)))

# O top de cada arquivo tem o mesmo nome do arquivo.
RTL_MODS := $(basename $(notdir $(MOD_SRCS)))

# Assertions em módulos separados, ligados ao RTL com `bind` (o RTL não muda).
# Entram onde o Verilator roda (lint e testes), depois do RTL que elas ligam.
# Ficam fora do Yosys (synth e fpga): assertions não viram hardware.
SVA_SRCS := $(call find_sv,sva,*.sv)
$(call check_unique,$(SVA_SRCS))

# Propriedades para a verificação formal: formal/<módulo>_formal.sv, ligado ao
# módulo com `bind`. Só o `make formal` lê estes arquivos (Yosys + SymbiYosys);
# eles ficam fora do Verilator, porque um assume viraria um assert na simulação.
FORMAL_SRCS := $(call find_sv,formal,*_formal.sv)
FORMALS := $(patsubst %_formal,%,$(basename $(notdir $(FORMAL_SRCS))))
$(call check_unique,$(FORMAL_SRCS))

# Testbenches: tb/<módulo>_tb.sv, top <módulo>_tb. O selfcheck_fail_tb é
# tratado à parte (ele tem que falhar).
TB_SRCS := $(call find_sv,tb,*_tb.sv)
TESTS := $(filter-out selfcheck_fail,$(patsubst %_tb,%,$(basename $(notdir $(TB_SRCS)))))
$(call check_unique,$(TB_SRCS))

# Designs da placa: fpga/<design>_top.sv, top <design>_top. Os outros .sv de
# fpga/ são módulos só de FPGA, usados por todos os designs (power-on reset).
# Os pinos ficam sempre em fpga/nexys-a7.xdc, compartilhado por todos.
FPGA_TOPS := $(call find_sv,fpga,*_top.sv)
FPGA_COMMON_SRCS := $(call find_sv,fpga,*.sv,-not -name '*_top.sv')
DESIGNS := $(patsubst %_top,%,$(basename $(notdir $(FPGA_TOPS))))
$(call check_unique,$(FPGA_TOPS) $(FPGA_COMMON_SRCS))

# ---------------------------------------------------------------------------
# Módulos na linha de comando: `make test counter`
# ---------------------------------------------------------------------------

# O make lê cada palavra da linha de comando como um alvo. Quando um dos VERBS
# aparece, as outras palavras que não são alvos deste Makefile são nomes de
# módulos: vão para MODULES e viram alvos que não fazem nada (no fim deste
# arquivo). Sem módulos, cada verbo age sobre todos. Para fpga, os nomes são
# designs (blink) em vez de módulos.
#   make test                    todos os testbenches, mais o selfcheck
#   make test counter            só tb/counter_tb.sv
#   make lint counter outro
#   make fpga blink              bitstream de fpga/blink_top.sv
#   make coverage counter        relatório de cobertura funcional
#   make schematic counter       esquemático do RTL no navegador
#   make debug counter           tudo de uma vez (veja o alvo debug)
#   make formal counter          prova formal de formal/counter_formal.sv
#   make mutation counter        mede o testbench de counter com mutantes (MCY)
#   make new logica/meu_modulo   cria rtl/logica/meu_modulo.sv e o testbench
#   make rename antigo novo      renomeia o módulo, o testbench e as referências
# Para new e rename, os nomes são caminhos dentro de rtl/ (veja os alvos).
# Para rename, a ordem importa: primeiro o antigo, depois o novo.
VERBS := test xcelium waves coverage debug lint synth schematic formal mutation fpga new rename
TARGETS := help setup tools tools-prune selfcheck clean $(VERBS) \
    $(addsuffix -%,$(VERBS) check)

GIVEN_VERBS := $(filter $(VERBS),$(MAKECMDGOALS))
ifneq ($(GIVEN_VERBS),)
  MODULES := $(filter-out $(TARGETS),$(MAKECMDGOALS))
endif

# `make test waves counter` é ambíguo: qual verbo recebe o módulo?
ifneq ($(MODULES),)
  ifneq ($(words $(GIVEN_VERBS)),1)
    $(error Módulos só podem vir depois de um destes: $(VERBS). Recebi: $(GIVEN_VERBS))
  endif
endif

ifneq ($(filter waves,$(MAKECMDGOALS)),)
  ifeq ($(MODULES),)
    $(error Uso: make waves <módulo>. Testbenches encontrados: $(or $(TESTS),(nenhum)))
  endif
endif

# ---------------------------------------------------------------------------
# Flags
# ---------------------------------------------------------------------------

# --binary já implica --timing. -j 0 usa todos os núcleos para compilar.
VERILATOR_TB_FLAGS := --binary --assert --x-assign unique --x-initial unique \
    -Irtl -Irtl/pkg -j 0 --quiet

# Trace FST para waves e debug. Por padrão o Verilator deixa fora do dump
# qualquer array desempacotado com mais de 32 elementos (memórias, banco de
# registradores). --trace-max-array aumenta esse limite.
VERILATOR_TRACE_FLAGS = --trace-fst --trace-max-array 1024 $(VERILATOR_FST_FLAGS)

# Flags de build com trace para o testbench de $(1). Os testbenches não gravam
# as ondas: scripts/tb_dump.sv faz isso, ligado ao testbench por um `bind` cujo
# alvo vem de -DTB_TOP.
trace_flags = $(VERILATOR_TRACE_FLAGS) -DTB_TOP=$(1)_tb scripts/tb_dump.sv

# Repassadas ao make que o Verilator chama para compilar o C++. LINK também
# precisa ser o mesmo compilador (senão a ligação usa o g++ do sistema).
# PYTHON3 é o da OSS CAD Suite, usado por um script interno do Verilator.
VERILATOR_MAKEFLAGS := -MAKEFLAGS "CXX=$(CXX)" -MAKEFLAGS "LINK=$(CXX)" \
    -MAKEFLAGS "PYTHON3=$(TOOLS_DIR)/bin/tabbypy3"

# O Verilator sempre liga com -latomic. No RHEL/Rocky 9 o pacote libatomic
# costuma faltar (instalar exige root) e a ligação falha. Em x86-64 as
# operações atômicas que o Verilator usa não precisam dessa biblioteca, então
# a tiramos nesse caso.
ifeq ($(shell echo 'int main(){}' | $(CXX) -x c++ - -o /dev/null -latomic 2>/dev/null && echo ok),)
  VERILATOR_MAKEFLAGS += -MAKEFLAGS "CFG_LDLIBS_THREADS=-pthread"
endif

# --trace-fst (make waves) inclui <lz4.h> e liga com -llz4. O RHEL/Rocky 9
# distribui o lz4.h num pacote separado (lz4-devel), que costuma faltar em
# máquinas sem root. Nesse caso o `make tools` compila uma cópia local em
# .tools/ e apontamos o compilador para ela.
LZ4_DIR := $(TOOLS_ROOT)/lz4-$(LZ4_VERSION)
ifeq ($(shell echo 'int main() { return LZ4_compressBound(1) > 0 ? 0 : 1; }' | $(CXX) -x c++ -include lz4.h - -o /dev/null -llz4 2>/dev/null && echo ok),)
  VERILATOR_FST_FLAGS := -CFLAGS -I$(LZ4_DIR)/include -LDFLAGS -L$(LZ4_DIR)/lib
endif

# ccache (opcional): se estiver instalado no host, acelera a recompilação do
# C++ gerado pelo Verilator. O cache fica em .tools/ccache, limitado a 1 GB; o
# ccache apaga as entradas mais antigas quando chega ao limite.
ifneq ($(shell command -v ccache 2>/dev/null),)
  VERILATOR_MAKEFLAGS += -MAKEFLAGS "OBJCACHE=ccache"
  export CCACHE_DIR := $(TOOLS_ROOT)/ccache
  export CCACHE_MAXSIZE := 1G
endif

# Placa: Digilent Nexys A7-100T, com uma Artix-7 XC7A100T, encapsulamento
# CSG324, speed grade -1. Os pinos estão em fpga/nexys-a7.xdc.
BOARD := Nexys A7-100T
FPGA_PART := xc7a100tcsg324-1
BOARD_XDC := fpga/nexys-a7.xdc
FPGA_BUILD := build/fpga

# --x-initial unique só sorteia os valores iniciais se pedirmos na execução.
# Isso ajuda a achar registradores que dependem de um valor de power-up.
SIM_ARGS = +verilator+seed+$(SEED) +verilator+rand+reset+2 $(PLUSARGS)

# Plusargs extras repassados a todo binário de simulação, para ajustar o
# testbench sem recompilar. O testbench lê com $$value$$plusargs, por exemplo:
#   PLUSARGS="+n=50" make test counter
# Plusargs que o testbench não lê são ignorados.
PLUSARGS ?=

# Profundidade da verificação formal, em ciclos de clock: o caso base da prova
# confere esse número de ciclos depois do reset, a indução olha essa janela, e
# o cover procura cada `cover` até ela. Mais ciclos, prova mais demorada.
#   DEPTH=40 make formal counter
DEPTH ?= 20

# Teste de mutação (make mutation): quantos mutantes criar e quantos segundos
# cada simulação pode levar antes de contar como reprovada (um mutante pode
# prender o testbench num laço).
#   MUTANTS=300 make mutation counter
MUTANTS ?= 100
MUTATION_TIMEOUT ?= 60

# Mensagem de falha do testbench de $(2), com o comando `make $(1) $(2)` que
# reproduz a mesma rodada (mesma seed e plusargs).
fail_msg = $(2): FALHOU com a seed $(SEED). Para reproduzir: SEED=$(SEED)$(if $(PLUSARGS), PLUSARGS='$(PLUSARGS)') make $(1) $(2)

# Um testbench só passa se imprimir uma linha só com PASS (o $display("PASS")
# antes do $finish). Sair com código zero não basta: um testbench vazio, ou
# um que termina antes de verificar tudo, também sai com zero.
no_pass_msg = $(1): ERRO: o testbench terminou sem imprimir PASS (falta o \$$display(\"PASS\") antes do \$$finish).

# Roda o binário $(1) do testbench de $(2) com a seed do make. $(3) são
# argumentos extras da simulação. A saída vai para a tela e para run.log, ao
# lado do binário, onde o PASS é procurado. O sh não tem pipefail (o pipe
# devolveria o código do tee), então o código de saída do binário passa pelo
# arquivo status. Um código zero sem PASS vira 1.
#
# O run_tb não sai com erro: só grava o veredito no status. Quem sai é o
# check_tb, chamado depois, para que um alvo possa fazer algo entre os dois
# mesmo quando o teste falhou (o `make waves` abre as ondas até a falha).
define run_tb
	@echo "$(2): seed $(SEED)"
	@{ $(1) $(SIM_ARGS) $(3); echo $$? >$(dir $(1))status; } 2>&1 | tee $(dir $(1))run.log; \
	if [ "$$(cat $(dir $(1))status)" = 0 ] && ! grep -qx PASS $(dir $(1))run.log; then \
	    echo "$(call no_pass_msg,$(2))"; \
	    echo 1 >$(dir $(1))status; \
	fi
endef

# Sai com o erro do run_tb do binário $(1), do testbench de $(2), se ele falhou.
# A seed aparece de novo, junto com o comando `make $(3) $(2)` que reproduz a
# mesma rodada.
define check_tb
	@status=$$(cat $(dir $(1))status); \
	if [ "$$status" != 0 ]; then \
	    echo "$(call fail_msg,$(3),$(2))"; \
	    exit $$status; \
	fi
endef

# Põe a onda $(1), que o simulador acabou de gravar, no lugar de $(2), a que o
# visualizador abre. Sem $(1) (a simulação não gravou nada), apaga $(2), para
# nunca abrir as ondas de uma rodada anterior.
#
# Por que não gravar direto em $(2): o simulador escreve o arquivo aos pedaços
# durante a rodada, e o Surfer aberto nele vê cada pedaço como uma mudança. Com
# o recarregamento automático (autoreload_files = "Always"), eram dezenas de
# recargas ao mesmo tempo, de um arquivo pela metade, que atropelavam umas às
# outras ("Did we just parse the body twice?"); sem ele, a pergunta "Reload?"
# aparece antes de a simulação acabar. Gravando em $(1) e copiando no fim, o
# Surfer vê o arquivo mudar uma ou duas vezes, já completo.
#
# Copia (cp) em vez de renomear (mv) de propósito: testado com o Surfer da
# OSS CAD Suite, ele não percebe um arquivo novo renomeado por cima do aberto.
define publish_wave
	@if [ -f $(1) ]; then cp $(1) $(2) && rm $(1); else rm -f $(2); fi
endef

# Abre a onda $(1) no $(VIEWER), em segundo plano, para o make voltar na hora.
# A saída do visualizador vai para $(2). Sem display (ssh, CI) só avisa. Com
# $(3) não vazio, a falta do arquivo não é avisada (o `make formal` só tem
# onda quando a prova falha).
#
# Se o $(VIEWER) já está aberto com esse arquivo, não abre outro: o Surfer
# percebe que o arquivo mudou e pergunta se recarrega ("File on disk has
# changed. Reload?"), ou recarrega sozinho com autoreload_files = "Always" no
# .surfer/config.toml (veja o publish_wave); no GTKWave, é File > Reload
# Waveform. Para achar a
# janela aberta, o arquivo é passado com caminho absoluto, e procuramos em
# /proc/<pid>/cmdline um processo com um argumento igual a esse caminho e
# outro terminado no nome do visualizador. Não dá para usar `pgrep surfer`:
# o wrapper da OSS CAD Suite roda o Surfer pelo ld-linux, que vira o nome do
# processo. O grep -z separa os argumentos pelo NUL do cmdline, e o -x exige
# o argumento inteiro; assim o shell deste próprio recipe, que tem tudo num
# argumento só, não é confundido com a janela.
define open_viewer
	@if [ -z "$(VIEWER)" ]; then :; \
	elif [ ! -f $(1) ]; then \
	    $(if $(3),:,echo "nenhuma onda gravada em $(1): $(VIEWER) não foi aberto"); \
	elif [ -z "$$DISPLAY$$WAYLAND_DISPLAY" ]; then \
	    echo "sem display: $(VIEWER) não foi aberto"; \
	elif grep -lsxzF -- "$(abspath $(1))" /proc/[0-9]*/cmdline \
	        | xargs -r grep -lszE -- '(^|/)$(notdir $(VIEWER))$$' | grep -q .; then \
	    echo "$(VIEWER) já está aberto com $(1): recarregue o arquivo nele"; \
	else \
	    echo "abrindo $(1) no $(VIEWER) (log em $(2))"; \
	    nohup $(VIEWER) $(abspath $(1)) >$(2) 2>&1 & \
	fi
endef

# Abre o esquemático da pasta $(1) no navegador. O `ossschem open` chama o
# xdg-open (ou o $$BROWSER) em segundo plano e volta na hora. VIEWER= (vazio)
# também desliga este, para um único jeito de não abrir nada.
define open_schematic
	@if [ -z "$(VIEWER)" ]; then :; \
	elif [ -z "$$DISPLAY$$WAYLAND_DISPLAY" ]; then \
	    echo "sem display: o esquemático não foi aberto"; \
	else \
	    echo "abrindo $(1)/index.html no navegador"; \
	    ossschem open $(1) >/dev/null; \
	fi
endef

# Compila o testbench de $(1) com todo o RTL em build/$(2)/. $(3) são flags extras,
# que podem trazer fontes (o scripts/tb_dump.sv do trace_flags). Elas vêm no fim
# para esses fontes entrarem depois do testbench: um arquivo sem `timescale
# herda o do anterior, e o Verilator reclama (TIMESCALEMOD) de um módulo sem
# timescale compilado antes de outros que têm.
# A pasta do testbench entra no -I para ele poder fazer `include de arquivos
# auxiliares (.svh) que estão ao lado dele, como um modelo de referência em
# classe. O Verilator não procura includes na pasta de quem inclui, só nos -I.
# Incluir em vez de compilar tudo de tb/ evita que as classes de um projeto
# apareçam nos testbenches de outro.
define build_tb
	@mkdir -p build/$(2)
	@echo "$(1): compilando o testbench"
	$(Q)verilator $(VERILATOR_TB_FLAGS) $(VERILATOR_MAKEFLAGS) \
	    -I$(dir $(call src_of,$(TB_SRCS),$(1)_tb.sv)) \
	    --top-module $(1)_tb --Mdir build/$(2) -o $(1)_tb \
	    $(RTL_SRCS) $(SVA_SRCS) $(call src_of,$(TB_SRCS),$(1)_tb.sv) $(3)
endef

# Falha com uma mensagem clara se o testbench de $* ainda não existe.
define require_tb
	@if [ -z "$(call src_of,$(TB_SRCS),$*_tb.sv)" ]; then \
	    echo "ERRO: tb/$*_tb.sv (ou tb/<pasta>/$*_tb.sv) não existe ou ainda não declara um módulo."; \
	    exit 1; \
	fi
endef

# O mesmo para o RTL de $*, usado por lint e synth.
define require_rtl
	@if [ -z "$(filter $*,$(RTL_MODS))" ]; then \
	    echo "ERRO: rtl/$*.sv (ou rtl/<pasta>/$*.sv) não existe ou ainda não declara um módulo."; \
	    exit 1; \
	fi
endef

# O mesmo para as propriedades formais de $*, usado por formal.
define require_formal
	@if [ -z "$(filter $*,$(FORMALS))" ]; then \
	    echo "ERRO: formal/$*_formal.sv (ou formal/<pasta>/$*_formal.sv) não existe ou ainda não declara um módulo."; \
	    echo "Modelo: formal/counter_formal.sv"; \
	    exit 1; \
	fi
endef

# O mesmo para o top da placa do design $*, usado por fpga.
define require_top
	@if [ -z "$(filter $*,$(DESIGNS))" ]; then \
	    echo "ERRO: fpga/$*_top.sv (ou fpga/<pasta>/$*_top.sv) não existe ou ainda não declara um módulo."; \
	    exit 1; \
	fi
endef

# ---------------------------------------------------------------------------
# Alvos
# ---------------------------------------------------------------------------

.PHONY: help setup tools tools-prune check-tools check-slang check-vivado check-ossschem check-xcelium lint test xcelium selfcheck synth waves coverage schematic formal mutation debug fpga new rename clean

help:
	@echo "Alvos:"
	@echo "  make setup            setup completo: ferramentas, lint e testes"
	@echo "  make tools            instala as ferramentas do tools.lock em .tools/"
	@echo "  make tools-prune      apaga versões da OSS CAD Suite e do ossschem fora do tools.lock"
	@echo "  make lint [módulo]    lint do RTL (Verilator -Wall e sv-elab)"
	@echo "  make test             roda todos os testbenches (inclui o selfcheck)"
	@echo "  make test <módulo>    roda um testbench, ex.: make test counter"
	@echo "  make xcelium [módulo] roda testbenches no Xcelium (xrun no PATH), em build/<módulo>-xcelium/;"
	@echo "                        com nome, grava .vcd e abre no Surfer, mesmo se o teste falhar"
	@echo "  make selfcheck        confirma que um assert que falha reprova o teste"
	@echo "  make synth [módulo]   verifica a síntese (Yosys, synth_xilinx)"
	@echo "  make waves <módulo>   roda um testbench com ondas (build/<módulo>-waves/) e abre"
	@echo "                        o Surfer, mesmo se o teste falhar"
	@echo "  make coverage [módulo] roda com cobertura e mostra o relatório dos covergroups"
	@echo "  make schematic [módulo] esquemático do RTL (ossschem), aberto no navegador"
	@echo "  make formal [módulo]  prova formal de formal/<módulo>_formal.sv (SymbiYosys);"
	@echo "                        abre o contraexemplo quando falha"
	@echo "  make mutation [módulo] mede o testbench com mutantes do RTL (MCY): quantos"
	@echo "                        defeitos ele pega; MUTANTS=N (padrão $(MUTANTS))"
	@echo "  make debug [módulo]   tudo: lint, synth, esquemático e uma simulação com ondas"
	@echo "                        e cobertura (as ondas saem mesmo se o teste falhar)"
	@echo "  make fpga [design]    bitstream de fpga/<design>_top.sv (Yosys + Vivado), com resumo"
	@echo "  make new <caminho>    esqueleto de rtl/<caminho>.sv, tb/<caminho>_tb.sv e"
	@echo "                        formal/<caminho>_formal.sv, ex.: make new logica/meu_modulo"
	@echo "  make rename <módulo> <novo> renomeia rtl/, tb/, formal/ e sva/ do módulo e troca"
	@echo "                        o nome em todo o HDL; confira com git diff"
	@echo "  make clean            apaga build/"
	@echo ""
	@echo "Todos os alvos acima que recebem nomes aceitam vários: make test a b"
	@echo "Completar com TAB no bash e no fish: veja scripts/completion/."
	@echo ""
	@echo "Variáveis: SEED=$(SEED_INFO) CXX=$(CXX) VIEWER=$(VIEWER) DEPTH=$(DEPTH) MUTANTS=$(MUTANTS)"
	@echo "           PLUSARGS=\"+nome=valor ...\" repassa plusargs ao testbench"
	@echo "           V=1 mostra os comandos do verilator e do yosys"
	@echo "Placa:     $(BOARD) ($(FPGA_PART))"
	@echo "Vivado:    $(or $(VIVADO),(não encontrado; só o make fpga precisa dele))"
	@echo "Módulos encontrados:     $(or $(RTL_MODS),(nenhum))"
	@echo "Testbenches encontrados: $(or $(TESTS),(nenhum))"
	@echo "Designs encontrados:     $(or $(DESIGNS),(nenhum))"
	@echo "Provas formais:          $(or $(FORMALS),(nenhuma))"

tools:
	CXX="$(CXX)" bash scripts/setup-tools.sh

# Setup completo para começar a programar: instala as ferramentas e roda lint
# e testes uma vez, provando que o fluxo funciona nesta máquina. lint e test
# rodam num make novo porque a detecção do sv-elab (no início deste arquivo)
# acontece quando o Makefile é lido, antes de as ferramentas existirem.
setup: tools
	$(MAKE) lint test
	@echo ""
	@echo "Setup concluído. Próximos passos:"
	@echo "  - make new <módulo>    cria o RTL e o testbench (modelo: tb/counter_tb.sv)"
	@echo "  - make test <módulo>   roda um testbench"
	@echo "  - make waves <módulo>  escreve build/<módulo>-waves/<módulo>.fst e abre no Surfer"
	@echo "  - make fpga blink      gera o bitstream do exemplo (precisa do Vivado)"
	@echo "  - make help            lista todos os alvos"

# Aceita KEEP="data1 data2" e YES=1 (pelo ambiente).
tools-prune:
	bash scripts/prune-tools.sh

check-tools:
	@if [ ! -d "$(TOOLS_DIR)" ]; then \
	    echo "ERRO: $(TOOLS_DIR) não existe. Rode \`make tools\`."; \
	    exit 1; \
	fi

check-slang: check-tools
	@if [ "$(SLANG_MODE)" != builtin ] && [ "$(SLANG_MODE)" != plugin ]; then \
	    echo "ERRO: o Yosys em $(TOOLS_DIR) não tem read_slang (sv-elab)."; \
	    exit 1; \
	fi

check-ossschem: check-tools
	@if [ ! -x "$(OSSSCHEM_DIR)/bin/ossschem" ]; then \
	    echo "ERRO: $(OSSSCHEM_DIR) não existe. Rode \`make tools\`."; \
	    exit 1; \
	fi

check-vivado:
	@if [ -z "$(VIVADO)" ] || [ ! -x "$(VIVADO)" ]; then \
	    echo "ERRO: Vivado não encontrado (o make fpga usa para place & route e bitstream)."; \
	    echo "Ponha o vivado no PATH ou indique onde está: make fpga VIVADO=/caminho/bin/vivado"; \
	    exit 1; \
	fi

check-xcelium:
	@if ! command -v "$(XRUN)" >/dev/null 2>&1; then \
	    echo "ERRO: Xcelium não encontrado (só o make xcelium usa; o make test não precisa dele)."; \
	    echo "Ponha o xrun no PATH ou indique onde está: make xcelium XRUN=/caminho/bin/xrun"; \
	    exit 1; \
	fi

# --- lint -------------------------------------------------------------------

lint: $(addprefix lint-,$(or $(MODULES),$(RTL_MODS)))

lint-%: check-slang
	$(require_rtl)
	$(Q)verilator --lint-only -Wall --quiet -Irtl -Irtl/pkg --top-module $* $(RTL_SRCS) $(SVA_SRCS)
	$(Q)yosys -q $(SLANG_LOAD) -p "read_slang -DSYNTHESIS -I rtl -I rtl/pkg --top $* $(RTL_SRCS); hierarchy -check -top $*"
	@echo "lint $*: ok"

# --- testes -----------------------------------------------------------------

# Com módulos na linha de comando, só os testbenches deles rodam (sem selfcheck).
test: $(if $(MODULES),,selfcheck) $(addprefix test-,$(or $(MODULES),$(TESTS)))

test-%: check-tools
	$(require_tb)
	$(call build_tb,$*,$*)
	$(call run_tb,build/$*/$*_tb,$*)
	$(call check_tb,build/$*/$*_tb,$*,test)

# selfcheck_fail_tb tem um assert que falha de propósito. Este alvo só passa
# se o binário compila e depois sai com código diferente de zero.
selfcheck: check-tools
	$(call build_tb,selfcheck_fail,selfcheck_fail)
	@if build/selfcheck_fail/selfcheck_fail_tb $(SIM_ARGS) >build/selfcheck_fail/run.log 2>&1; then \
	    cat build/selfcheck_fail/run.log; \
	    echo "selfcheck: ERRO: selfcheck_fail_tb passou, mas devia falhar."; \
	    exit 1; \
	else \
	    echo "selfcheck: ok (selfcheck_fail_tb falhou com código $$?, como esperado)"; \
	fi

# --- Xcelium ----------------------------------------------------------------

# Roda o mesmo testbench do `make test` no Xcelium (xrun), como segundo
# simulador. Fica fora do `make test` e do CI.
#
# O Xcelium é mais rígido que o Verilator (não aceita usar um sinal antes da
# declaração, por exemplo), então compilar todo o rtl/ faria um erro num
# módulo de outro exercício reprovar este. Por isso o slang (OSS CAD Suite)
# elabora o testbench primeiro e lista só os arquivos que ele usa, em ordem de
# dependência (pacotes antes dos módulos): --depfile-trim tira os que ninguém
# instancia e --Mmodule deixa de fora os .svh, que entram por `include. Erros
# do slang são ignorados aqui; quem dá o veredito é o xrun.
#
# As assertions de sva/ não são instanciadas por ninguém (entram por bind),
# então são acrescentadas pelo nome: sva/<módulo>_sva.sv entra quando
# <módulo> está na lista.
#
# Os modelos .v (V_SRCS) também entram na busca. Eles usam diretivas antigas
# do Verilog-XL que o Xcelium aceita e o slang não conhece; o slang só pula
# essas linhas.
XCELIUM_LEGACY_DIRECTIVES := suppress_faults nosuppress_faults enable_portfaults \
    disable_portfaults expand_vectornets noexpand_vectornets autoexpand_vectornets

# -timescale vale só para os arquivos sem `timescale (o Xcelium reprova uma
# mistura de arquivos com e sem). O .sv é lido como SystemVerilog e o .v como
# Verilog, pela extensão. -svseed é a seed do randomize() e do $urandom.
XRUN_FLAGS := -64bit -q -nocopyright -timescale 1ns/1ps -incdir $(CURDIR)/rtl -incdir $(CURDIR)/rtl/pkg

# Com o nome na linha de comando (make xcelium counter), a simulação grava as
# ondas em build/<módulo>-xcelium/<módulo>.vcd e abre no $(VIEWER) (Surfer),
# como o `make waves` faz com o Verilator, também quando o teste falha (com as
# ondas até a falha). Sem nome (todos os testbenches) não grava nada.
# O VCD vem do mesmo scripts/tb_dump.sv do `make waves`, ligado ao testbench
# por bind (-define TB_TOP) e acionado pelo +dumpfile. O Xcelium grava VCD com
# $dumpvars (não grava FST), e só deixa ler os sinais com -access +r.
#
# O VCD só guarda bits: um enum (fsm_t state) chegaria ao Surfer como número.
# Por isso o slang também grava o AST elaborado (--ast-json), com o tipo de
# cada sinal, e o scripts/vcd-enums.py põe no VCD as tabelas de enum no
# formato do GTKWave, que o Surfer mostra com os nomes (IDLE, RUN...).
XCELIUM_WAVES := $(MODULES)

xcelium: $(addprefix xcelium-,$(or $(MODULES),$(TESTS)))

# O xrun roda dentro de build/<módulo>-xcelium/, onde ele grava a biblioteca
# compilada (xcelium.d) e o log; por isso os caminhos do files.f e do .vcd são
# absolutos. O veredito segue o do `make test`: código de saída zero e uma
# linha PASS. O xrun grava em <módulo>.part.vcd, que só no fim vai para o
# <módulo>.vcd (publish_wave), para o Surfer aberto não recarregar o arquivo
# pela metade; sem onda nova, o .vcd antigo é apagado.
xcelium-%: check-tools check-xcelium
	$(require_tb)
	@mkdir -p build/$*-xcelium
	@rm -f build/$*-xcelium/deps.txt build/$*-xcelium/status build/$*-xcelium/$*.part.vcd build/$*-xcelium/ast.json
	@echo "$*: listando os arquivos do testbench (slang)"
	$(Q)slang -q --allow-use-before-declare --timescale 1ns/1ps \
	    $(addprefix --ignore-directive ,$(XCELIUM_LEGACY_DIRECTIVES)) \
	    -I rtl -I rtl/pkg -I $(dir $(call src_of,$(TB_SRCS),$*_tb.sv)) \
	    --top $*_tb --depfile-trim --Mmodule build/$*-xcelium/deps.txt \
	    $(if $(XCELIUM_WAVES),--ast-json build/$*-xcelium/ast.json) \
	    $(RTL_SRCS) $(V_SRCS) $(call src_of,$(TB_SRCS),$*_tb.sv) \
	    >build/$*-xcelium/slang.log 2>&1 || true
	@if ! grep -q '_tb\.sv$$' build/$*-xcelium/deps.txt 2>/dev/null; then \
	    cat build/$*-xcelium/slang.log; \
	    echo "$*: ERRO: o slang não conseguiu listar os arquivos do testbench (log acima)."; \
	    exit 1; \
	fi
	@{ cat build/$*-xcelium/deps.txt; \
	   for f in $$(cat build/$*-xcelium/deps.txt); do \
	       n=$$(basename $$f); n=$${n%.*}; \
	       for s in $(SVA_SRCS); do case $$s in */$${n}_sva.sv) echo $$s ;; esac; done; \
	   done; \
	   $(if $(XCELIUM_WAVES),echo scripts/tb_dump.sv;) \
	 } | sed 's|^|$(CURDIR)/|' >build/$*-xcelium/files.f
	@echo "$*: seed $(SEED)"
	@cd build/$*-xcelium && { \
	    $(XRUN) $(XRUN_FLAGS) \
	        $(if $(XCELIUM_WAVES),-access +r -define TB_TOP=$*_tb +dumpfile=$(CURDIR)/build/$*-xcelium/$*.part.vcd) \
	        -incdir $(CURDIR)/$(dir $(call src_of,$(TB_SRCS),$*_tb.sv)) \
	        -top $*_tb -svseed $(SEED) -l run.log -f files.f $(PLUSARGS); \
	    echo $$? >status; }
	@if [ "$$(cat build/$*-xcelium/status)" = 0 ] && ! grep -qx PASS build/$*-xcelium/run.log; then \
	    echo "$(call no_pass_msg,$*)"; \
	    echo 1 >build/$*-xcelium/status; \
	fi
ifneq ($(XCELIUM_WAVES),)
	@if [ -f build/$*-xcelium/$*.part.vcd ] && [ -f build/$*-xcelium/ast.json ]; then \
	    tabbypy3 scripts/vcd-enums.py build/$*-xcelium/ast.json \
	        build/$*-xcelium/$*.part.vcd build/$*-xcelium/$*.part.vcd.tmp \
	    && mv build/$*-xcelium/$*.part.vcd.tmp build/$*-xcelium/$*.part.vcd; \
	fi
	$(call publish_wave,build/$*-xcelium/$*.part.vcd,build/$*-xcelium/$*.vcd)
	@if [ -f build/$*-xcelium/$*.vcd ]; then echo "ondas em build/$*-xcelium/$*.vcd"; fi
	$(call open_viewer,build/$*-xcelium/$*.vcd,build/$*-xcelium/viewer.log)
endif
	$(call check_tb,build/$*-xcelium/run.log,$*,xcelium)
	@echo "xcelium $*: ok"

waves: $(addprefix waves-,$(MODULES))

# Build separado do `make test` (com trace), para os dois não se recompilarem
# um ao outro trocando as flags. As ondas ficam em build/<módulo>-waves/: o
# simulador grava em <módulo>.part.fst, que só no fim vai para o <módulo>.fst
# (publish_wave); sem onda nova, o .fst antigo é apagado. Como no
# debug, um teste que falha ainda abre o visualizador com as ondas até a
# falha, e só depois o make sai com o erro.
waves-%: check-tools
	$(require_tb)
	$(call build_tb,$*,$*-waves,$(call trace_flags,$*))
	@rm -f build/$*-waves/$*.part.fst
	$(call run_tb,build/$*-waves/$*_tb,$*,+dumpfile=build/$*-waves/$*.part.fst)
	$(call publish_wave,build/$*-waves/$*.part.fst,build/$*-waves/$*.fst)
	@if [ -f build/$*-waves/$*.fst ]; then echo "ondas em build/$*-waves/$*.fst"; fi
	$(call open_viewer,build/$*-waves/$*.fst,build/$*-waves/viewer.log)
	$(call check_tb,build/$*-waves/$*_tb,$*,waves)

# --- cobertura --------------------------------------------------------------

coverage: $(addprefix coverage-,$(or $(MODULES),$(TESTS)))

# --coverage-user liga só a cobertura escrita pelo autor (covergroups e
# `cover property`), sem a de linha e toggle, que poluiriam o relatório. A
# instrumentação deixa a simulação mais lenta, por isso fica num build
# separado do `make test`. O binário grava os contadores no coverage.dat
# quando chega ao $finish; um teste que falha no meio não gera relatório.
# O .dat antigo é apagado antes: o binário acrescentaria a ele, e o relatório
# misturaria rodadas diferentes.
coverage-%: check-tools
	$(require_tb)
	$(call build_tb,$*,$*-coverage,--coverage-user)
	@rm -f build/$*-coverage/coverage.dat
	$(call run_tb,build/$*-coverage/$*_tb,$*,+verilator+coverage+file+build/$*-coverage/coverage.dat)
	$(call check_tb,build/$*-coverage/$*_tb,$*,coverage)
	@verilator_coverage --filter-type covergroup --report hier \
	    build/$*-coverage/coverage.dat | tee build/$*-coverage/report.txt
	@echo "relatório em build/$*-coverage/report.txt"

# --- verificação formal -----------------------------------------------------

formal: $(addprefix formal-,$(or $(MODULES),$(FORMALS)))

# Prova as assertions de formal/<módulo>_formal.sv com o SymbiYosys (sby), que
# vem na OSS CAD Suite. O .sby sai do modelo scripts/formal.sby, com o RTL todo
# (o módulo pode ter submódulos) e só o arquivo formal deste módulo: o assume
# de um submódulo restringiria as entradas que o pai gera, e a prova do pai
# deixaria de valer. Os caminhos são absolutos porque o sby roda o Yosys
# dentro das pastas das tarefas.
#
# A saída do sby é longa; vai para sby.log, e o scripts/formal-summary.sh
# mostra só o veredito. Quando a prova falha, ele copia o contraexemplo para
# build/<módulo>-formal/<módulo>.vcd, que abre no $(VIEWER) (como no debug, só
# quando o módulo vem na linha de comando), e o make sai com o erro depois.
formal-%: check-slang
	$(require_formal)
	@mkdir -p build/$*-formal
	@rm -f build/$*-formal/$*.vcd build/$*-formal/status
	@sed -e 's|@DEPTH@|$(DEPTH)|' -e 's|@TOP@|$*|g' \
	    -e 's|@SLANG_PLUGIN@|$(if $(SLANG_LOAD),plugin -i slang)|' \
	    -e 's|@INCLUDES@|-I $(CURDIR)/rtl -I $(CURDIR)/rtl/pkg|' \
	    -e 's|@SOURCES@|$(abspath $(RTL_SRCS) $(call src_of,$(FORMAL_SRCS),$*_formal.sv))|' \
	    scripts/formal.sby >build/$*-formal/$*.sby
	@echo "formal $*: prove e cover com DEPTH=$(DEPTH) (log em build/$*-formal/sby.log)"
	$(Q)cd build/$*-formal && { sby -f $*.sby >sby.log 2>&1; \
	    bash $(CURDIR)/scripts/formal-summary.sh $* $(DEPTH); echo $$? >status; }
	$(if $(MODULES),$(call open_viewer,build/$*-formal/$*.vcd,build/$*-formal/viewer.log,quiet))
	@if [ "$$(cat build/$*-formal/status)" != 0 ]; then \
	    echo "formal $*: FALHOU. Para repetir: DEPTH=$(DEPTH) make formal $*"; \
	    exit 1; \
	fi
	@echo "formal $*: ok"

# --- teste de mutação -------------------------------------------------------

mutation: $(addprefix mutation-,$(or $(MODULES),$(TESTS)))

# Mede o testbench com o MCY: cria $(MUTANTS) cópias do RTL, cada uma com um
# defeito pequeno, e roda tb/<módulo>_tb.sv em cada uma (scripts/mutation.mcy
# e scripts/mutation-test.sh explicam o resto). Depende do test-%: com o RTL
# original o testbench tem que passar, senão todo mutante "seria pego".
#
# Passo a passo, em build/<módulo>-mutation/:
#   1. params.txt: os parâmetros que o testbench passa ao DUT
#      (counter #(.WIDTH(4)) dut), lidos da elaboração do testbench pelo
#      slang-hier. Sem eles o netlist sairia com os valores padrão, e não
#      encaixaria na instância do testbench. O DUT é a única instância de
#      <módulo> logo abaixo do testbench.
#   2. dut.il: o DUT elaborado pelo Yosys com esses parâmetros, com a
#      hierarquia (o testbench pode olhar dentro dele: dut.nram.mem). Roda da
#      raiz do repositório, como o make synth, para o $readmemh de uma ROM achar
#      o arquivo.
#   3. mcy init: sorteia os mutantes (com a seed do make, para repetir).
#   4. tasks/baseline: o netlist sem mutação nenhuma tem que passar no
#      testbench. Se não passa, o problema é da conversão, não dos mutantes.
#   5. mcy run: um mutante por núcleo, cada um compilando com -j 1. O ccache
#      reaproveita o C++ do testbench, que é o mesmo em todos os mutantes.
#      Os mutantes que passam no testbench vão para o teste de equivalência
#      (scripts/mutation-eq.sh, BMC de DEPTH ciclos): os que não mudam nenhuma
#      saída ficam fora da conta.
#
# O mcy init recusa uma pasta que já tem database/, por isso o rm -rf. As aspas
# do VERILATOR_MAKEFLAGS saem porque o script separa as flags por espaço
# (nenhum valor delas tem espaço).
#
# A rodada não reprova o make: a nota é para o autor do testbench decidir o
# que testar. Os que escaparam, com o arquivo e a linha, ficam em
# build/<módulo>-mutation/uncovered.txt; os equivalentes, em equivalent.txt.
MUTATION_TB = $(call src_of,$(TB_SRCS),$*_tb.sv)
MCY_SCRIPTS := $(TOOLS_DIR)/share/mcy/scripts

mutation-%: check-slang test-%
	@rm -rf build/$*-mutation && mkdir -p build/$*-mutation
	@hier=$$(slang-hier --params --allow-use-before-declare --timescale 1ns/1ps -I rtl -I rtl/pkg \
	        -I $(dir $(MUTATION_TB)) --top $*_tb $(RTL_SRCS) $(MUTATION_TB) 2>&1) || { \
	    echo "$$hier"; echo "mutation $*: ERRO ao elaborar o testbench com o slang-hier"; exit 1; }; \
	dut=$$(printf '%s\n' "$$hier" | grep -E '^Module="$*" Instance="$*_tb\.[^.]+"'); \
	if [ "$$(printf '%s' "$$dut" | grep -c .)" != 1 ]; then \
	    echo "mutation $*: ERRO: $*_tb precisa instanciar $* exatamente uma vez, logo abaixo do testbench"; \
	    exit 1; \
	fi; \
	printf '%s\n' "$$dut" | sed -n 's/.*Parameters: //p' \
	    | sed 's/, \([A-Za-z_][A-Za-z0-9_]*=\)/\n\1/g' | sed 's/^/-G /' \
	    | tr '\n' ' ' >build/$*-mutation/params.txt
	$(Q)yosys -q $(SLANG_LOAD) -l build/$*-mutation/elab.log \
	    -p "read_slang -DSYNTHESIS --best-effort-hierarchy -I rtl -I rtl/pkg --top $* $$(cat build/$*-mutation/params.txt) $(RTL_SRCS); prep -top $*; write_rtlil build/$*-mutation/dut.il"
	@sed -e 's|@SIZE@|$(MUTANTS)|' -e 's|@SEED@|$(SEED)|' \
	    -e 's|@DESIGN@|$(CURDIR)/build/$*-mutation/dut.il|' \
	    -e 's|@TEST_SCRIPT@|$(CURDIR)/scripts/mutation-test.sh|' \
	    -e 's|@EQ_SCRIPT@|$(CURDIR)/scripts/mutation-eq.sh|' \
	    scripts/mutation.mcy >build/$*-mutation/config.mcy
	@echo "mutation $*: $(MUTANTS) mutantes com a seed $(SEED), parâmetros do DUT: $$(cat build/$*-mutation/params.txt | sed 's/-G //g')"
	$(Q)cd build/$*-mutation && \
	    export MUT_REPO=$(CURDIR) MUT_TOP=$* MUT_TIMEOUT=$(MUTATION_TIMEOUT) \
	        MUT_DESIGN=$(CURDIR)/build/$*-mutation/dut.il MUT_DEPTH=$(DEPTH) \
	        MUT_SRCS='$(abspath $(filter-out $(call src_of,$(MOD_SRCS),$*.sv),$(RTL_SRCS)) $(MUTATION_TB))' \
	        MUT_VERILATOR='$(subst -j 0,-j 1,$(VERILATOR_TB_FLAGS)) $(subst ",,$(VERILATOR_MAKEFLAGS)) -I$(abspath $(dir $(MUTATION_TB))) -I$(CURDIR)/rtl -I$(CURDIR)/rtl/pkg' \
	        MUT_SIM_ARGS='$(SIM_ARGS)' && \
	    if ! mcy init >mcy.log 2>&1; then \
	        tail -n 30 mcy.log; echo "mutation $*: ERRO no mcy init (log em build/$*-mutation/mcy.log)"; exit 1; \
	    fi && \
	    mkdir -p tasks/baseline && : >tasks/baseline/input.txt && \
	    (cd tasks/baseline && SCRIPTS=$(MCY_SCRIPTS) bash $(CURDIR)/scripts/mutation-test.sh >logfile.txt) && \
	    if ! grep -qx '1 PASS' tasks/baseline/output.txt; then \
	        tail -n 30 tasks/baseline/logfile.txt tasks/baseline/sim.log 2>/dev/null; \
	        echo "mutation $*: ERRO: o testbench não passa com o netlist sem mutação (veja build/$*-mutation/tasks/baseline/)"; \
	        exit 1; \
	    fi && \
	    echo "mutation $*: netlist sem mutação passa no testbench; rodando os mutantes (log em build/$*-mutation/mcy.log)" && \
	    if ! mcy run -j $$(nproc) >>mcy.log 2>&1; then \
	        tail -n 30 mcy.log; echo "mutation $*: ERRO no mcy run (log em build/$*-mutation/mcy.log)"; exit 1; \
	    fi && \
	    bash $(CURDIR)/scripts/mutation-summary.sh $*

# --- síntese ----------------------------------------------------------------

synth: $(addprefix synth-,$(or $(MODULES),$(RTL_MODS)))

# Síntese do módulo sozinho, sem buffers de I/O e de clock (que só fazem
# sentido no top da placa), para a contagem de recursos refletir só a lógica.
synth-%: check-slang
	$(require_rtl)
	@mkdir -p build/synth
	$(Q)yosys -q $(SLANG_LOAD) -l build/synth/$*.log \
	    -p "read_slang -DSYNTHESIS -I rtl -I rtl/pkg --top $* $(RTL_SRCS); synth_xilinx -family xc7 -noiopad -noclkbuf -top $*; tee -o build/synth/$*.stat stat"
	@echo "synth $*: ok (sv-elab $(SLANG_MODE); relatório em build/synth/$*.stat)"

# --- esquemático ------------------------------------------------------------

schematic: $(addprefix schematic-,$(or $(MODULES),$(RTL_MODS)))

# O ossschem roda o Verilator com --json-only e transforma a árvore do design
# numa página HTML interativa em build/<módulo>-schematic/ (abre sem servidor).
# É o esquemático do RTL como escrito, não o netlist do Yosys. -DSYNTHESIS, como
# no lint e no synth, tira as assertions que ficam no RTL; sva/ fica de fora.
# Só abre o navegador quando os módulos vêm na linha de comando: `make
# schematic` sozinho gera o de todos, e abrir um por módulo seria demais.
schematic-%: check-ossschem
	$(require_rtl)
	@mkdir -p build/$*-schematic
	$(Q)ossschem build --top $* --out-dir build/$*-schematic \
	    --verilator $(TOOLS_DIR)/bin/verilator $(RTL_SRCS) \
	    -- -Irtl -Irtl/pkg -DSYNTHESIS >build/$*-schematic/ossschem.log 2>&1 || { \
	    cat build/$*-schematic/ossschem.log; \
	    exit 1; \
	}
	@echo "schematic $*: ok (build/$*-schematic/index.html)"
	$(if $(MODULES),$(call open_schematic,build/$*-schematic))

# --- debug ------------------------------------------------------------------

debug: $(addprefix debug-,$(or $(MODULES),$(TESTS)))

# Tudo de um módulo numa chamada só, para não ter que rodar de novo uma
# simulação demorada só porque faltaram as ondas ou a cobertura:
#   1. lint, synth e schematic do RTL de mesmo nome (se existir);
#   2. um único build do testbench com trace FST e cobertura, rodado uma vez.
# Ao contrário de waves, um teste que falha (num $fatal ou num assert) não
# interrompe o resto: as ondas até o ponto da falha ficam no FST (no $fatal o
# runtime do Verilator fecha o arquivo antes de sair), o visualizador abre, e
# só no fim o make sai com o erro. A cobertura de uma rodada que falhou não é
# gravada: o binário só a escreve no fim do main(), que o $fatal não alcança.
# Nem faria falta: o checker reprovou a rodada, e os bins que ficaram vazios
# só dizem que a simulação parou antes. Tudo fica em build/<módulo>-debug/.
#
# Os passos do item 1 são pré-requisitos, escolhidos com .SECONDEXPANSION: na
# segunda expansão (o $$ vira $) o $* já vale o nome do módulo, e o filter
# confere se rtl/ tem um módulo com ele.
.SECONDEXPANSION:
debug-%: check-tools check-ossschem \
    $$(addsuffix -$$*,$$(if $$(filter $$*,$$(RTL_MODS)),lint synth schematic))
	$(require_tb)
	$(call build_tb,$*,$*-debug,$(call trace_flags,$*) --coverage-user)
	@rm -f $(addprefix build/$*-debug/,$*.part.fst coverage.dat report.txt status run.log)
	@echo "$*: seed $(SEED)"
	@# Como no run_tb: saída na tela e em run.log, e terminar sem PASS também
	@# reprova (status 1), mesmo com código de saída zero.
	@{ build/$*-debug/$*_tb $(SIM_ARGS) +dumpfile=build/$*-debug/$*.part.fst \
	    +verilator+coverage+file+build/$*-debug/coverage.dat; \
	    echo $$? >build/$*-debug/status; } 2>&1 | tee build/$*-debug/run.log
	@if [ "$$(cat build/$*-debug/status)" = 0 ] && ! grep -qx PASS build/$*-debug/run.log; then \
	    echo "$(call no_pass_msg,$*)"; \
	    echo 1 >build/$*-debug/status; \
	fi
	@# O relatório inteiro vai para o arquivo; na tela, só o total do testbench
	@# e o de cada covergroup (nomes com até um ponto). Um testbench sem
	@# covergroup gera um coverage.dat só com o cabeçalho (sem linhas "C ").
	@if [ "$$(cat build/$*-debug/status)" != 0 ]; then \
	    echo "cobertura: não gravada (o teste falhou)"; \
	elif grep -q '^C ' build/$*-debug/coverage.dat 2>/dev/null; then \
	    verilator_coverage --filter-type covergroup --report hier \
	        build/$*-debug/coverage.dat >build/$*-debug/report.txt; \
	    awk 'NR == 1 || split($$1, part, ".") <= 2' build/$*-debug/report.txt; \
	    echo "relatório em build/$*-debug/report.txt"; \
	fi
	$(call publish_wave,build/$*-debug/$*.part.fst,build/$*-debug/$*.fst)
	@if [ -f build/$*-debug/$*.fst ]; then \
	    echo "ondas em build/$*-debug/$*.fst"; \
	fi
	$(if $(MODULES),$(call open_viewer,build/$*-debug/$*.fst,build/$*-debug/viewer.log))
	@status=$$(cat build/$*-debug/status); \
	if [ "$$status" != 0 ]; then \
	    echo "$(call fail_msg,debug,$*)"; \
	    exit $$status; \
	fi
	@echo "debug $*: ok"

# --- FPGA -------------------------------------------------------------------

fpga: $(addprefix fpga-,$(or $(MODULES),$(DESIGNS)))

# Síntese no Yosys (netlist EDIF), place & route e bitstream no Vivado
# (scripts/vivado-impl.tcl). O Vivado acha o top pelo nome do arquivo do
# netlist, daí <design>_top.edf. O resumo (scripts/fpga-summary.sh) aparece
# mesmo quando o timing falha; nesse caso o bitstream não é gerado. Os
# resultados da rodada anterior são apagados antes, para o resumo nunca
# mostrar dados velhos.
fpga-%: check-slang check-vivado
	$(require_top)
	@mkdir -p $(FPGA_BUILD)
	$(Q)yosys -q $(SLANG_LOAD) -l $(FPGA_BUILD)/$*-synth.log \
	    -p "read_slang -DSYNTHESIS -I rtl -I rtl/pkg --top $*_top $(RTL_SRCS) $(FPGA_COMMON_SRCS) $(call src_of,$(FPGA_TOPS),$*_top.sv); synth_xilinx -family xc7 -flatten -top $*_top -edif $(FPGA_BUILD)/$*_top.edf"
	@rm -f $(addprefix $(FPGA_BUILD)/$*,.bit -clocks.txt -util.rpt -timing.rpt -vivado.log)
	@echo "vivado: place & route e bitstream de $*_top (log em $(FPGA_BUILD)/$*-vivado.log)"
	@cd $(FPGA_BUILD) && \
	    "$(VIVADO)" -mode batch -nojournal -notrace -log $*-vivado.log \
	        -source $(CURDIR)/scripts/vivado-impl.tcl \
	        -tclargs $* $*_top.edf $(CURDIR)/$(BOARD_XDC) $(FPGA_PART) >/dev/null; \
	    status=$$?; \
	    bash $(CURDIR)/scripts/fpga-summary.sh $* "$* na $(BOARD)" || status=1; \
	    exit $$status
	@echo "fpga $*: ok (bitstream em $(FPGA_BUILD)/$*.bit)"

# --- módulo novo ------------------------------------------------------------

# Esqueleto de um módulo, do testbench e das propriedades formais dele
# (scripts/new-module.sh):
#   make new logica/meu_modulo
# cria rtl/logica/meu_modulo.sv (módulo meu_modulo), tb/logica/meu_modulo_tb.sv
# (módulo meu_modulo_tb) e formal/logica/meu_modulo_formal.sv (com o bind), só
# com um comentário a preencher e module/endmodule.
# O prefixo rtl/ e a extensão .sv são opcionais. Nunca sobrescreve um arquivo.
new:
	@bash scripts/new-module.sh $(MODULES)

# Renomeia um módulo (scripts/rename-module.sh):
#   make rename ram_ctrl ram_controller
#   make rename ram_ctrl memoria/ram_controller   (muda também de pasta)
# move rtl/, tb/, formal/ e sva/ do módulo e troca o nome, como palavra
# inteira, em todo o HDL. A troca é textual: confira com git diff. Recusa um nome novo que já existe no HDL.
rename:
	@bash scripts/rename-module.sh $(MODULES)

clean:
	rm -rf build

# Os nomes de módulos dados na linha de comando (veja MODULES) também são
# alvos. Esta regra faz com que não façam nada; o trabalho é do verbo que veio
# junto com eles.
ifneq ($(MODULES),)
.PHONY: $(MODULES)
$(MODULES):
	@:
endif
