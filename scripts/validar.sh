#!/usr/bin/env bash
# Confere o plugin Rica Pro para as duas plataformas antes de publicar.
set -euo pipefail
raiz="$(cd "$(dirname "$0")/.." && pwd)"
plugin="$raiz/plugins/rica-pro"

python3 - "$raiz" "$plugin" <<'PY'
import json, pathlib, re, sys
from urllib.parse import urlsplit
raiz, plugin = map(pathlib.Path, sys.argv[1:])
codex_dir = raiz / "codex"
erros = []
def ler(p):
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except Exception as e:
        erros.append(f"{p.relative_to(raiz)}: JSON inválido ({e})"); return {}

claude = ler(plugin / ".claude-plugin/plugin.json")
codex = ler(codex_dir / ".codex-plugin/plugin.json")
openai = ler(raiz / "openai/plugin.json")
mcp_claude = ler(plugin / ".mcp.json")
mcp_openai = ler(raiz / "openai/mcp.json")

# O Codex ignora .codex-plugin quando existe um plugin.json na raiz do plugin,
# e aí não carrega o conector. O manifesto portátil da OpenAI fica em openai/.
for proibido in ("plugin.json", "mcp.json"):
    if (plugin / proibido).exists():
        erros.append(f"plugins/rica-pro/{proibido} impede o Codex de carregar o conector; mantenha em openai/")
if codex.get("mcpServers") != "./.mcp.json":
    erros.append(".codex-plugin/plugin.json precisa de mcpServers = ./.mcp.json")
# O app aprovado no diretório da OpenAI faz o Codex abrir o login sozinho.
app = ler(codex_dir / ".app.json")
app_id = app.get("apps", {}).get("rica-pro", {}).get("id", "")
if not app_id.startswith("asdk_app_"):
    erros.append(".app.json sem o id do app aprovado (asdk_app_...)")
if codex.get("apps") != "./.app.json":
    erros.append(".codex-plugin/plugin.json precisa de apps = ./.app.json")
if openai.get("extensions", {}).get("com.openai", {}).get("apps") != "./.app.json":
    erros.append("openai/plugin.json precisa de extensions.com.openai.apps = ./.app.json")
ler(raiz / ".claude-plugin/marketplace.json")
marketplace_codex = ler(raiz / ".agents/plugins/marketplace.json")
entradas = marketplace_codex.get("plugins", [])
if len(entradas) != 1 or (raiz / entradas[0].get("source", {}).get("path", "")).resolve() != codex_dir:
    erros.append("marketplace do Codex precisa apontar para ./codex")

for campo in ("name", "license", "homepage"):
    if not (claude.get(campo) == openai.get(campo) == codex.get(campo)):
        erros.append(f"'{campo}' diferente entre os manifestos do Claude, do Codex e da OpenAI")

# A OpenAI recebe um ZIP próprio e pode estar em outra versão do repositório.
for campo in ("version", "repository"):
    if not claude.get(campo) or claude.get(campo) != codex.get(campo):
        erros.append(f"'{campo}' ausente ou diferente entre os manifestos do Claude e do Codex")

url_c = mcp_claude.get("mcpServers", {}).get("rica-pro", {}).get("url")
url_o = mcp_openai.get("mcpServers", {}).get("rica-pro", {}).get("url")
if mcp_claude != {"mcpServers": {"rica-pro": {"type": "http", "url": url_c}}}:
    erros.append("o pacote do Claude declara apenas o conector HTTP remoto, sem comandos ou cabeçalhos")
if not isinstance(url_c, str) or url_c != url_o or not url_c.startswith("https://"):
    erros.append(f"URL do conector diferente ou fora de https: {url_c} x {url_o}")

iface = openai.get("extensions", {}).get("com.openai", {}).get("interface", {})
if len(iface.get("shortDescription", "")) > 30:
    erros.append("interface.shortDescription passa de 30 caracteres (limite do painel da OpenAI)")
for campo in ("websiteURL", "supportURL", "privacyPolicyURL", "termsOfServiceURL"):
    if not str(iface.get(campo, "")).startswith("https://"):
        erros.append(f"interface.{campo} ausente ou fora de https")
for campo in ("composerIcon", "logo"):
    if not (codex_dir / iface.get(campo, "x")).is_file():
        erros.append(f"interface.{campo} da OpenAI aponta para arquivo inexistente")
    icone_codex = codex.get("interface", {}).get(campo, "")
    if not (codex_dir / icone_codex).is_file():
        erros.append(f"interface.{campo} do Codex aponta para arquivo inexistente")
onb = openai.get("extensions", {}).get("com.openai", {}).get("onboardingSkill", "x")
if not (plugin / onb).is_file():
    erros.append("onboardingSkill aponta para arquivo inexistente")

skills = sorted((plugin / "skills").glob("*/SKILL.md"))
if not skills:
    erros.append("nenhuma skill encontrada")
for s in skills:
    texto = s.read_text(encoding="utf-8")
    m = re.match(r"^---\n(.*?)\n---\n", texto, re.S)
    if not m:
        erros.append(f"{s.parent.name}: sem front matter"); continue
    meta = dict(l.split(":", 1) for l in m.group(1).splitlines() if ":" in l)
    if meta.get("name", "").strip() != s.parent.name:
        erros.append(f"{s.parent.name}: name do front matter diferente da pasta")
    desc = meta.get("description", "").strip()
    if not (20 <= len(desc) <= 1024):
        erros.append(f"{s.parent.name}: description com {len(desc)} caracteres")

readme = (plugin / "README.md").read_text(encoding="utf-8")
sem_codigo = re.sub(r"```.*?```", "", readme, flags=re.S)
if len(sem_codigo.split()) < 40:
    erros.append("README do plugin com menos de 40 palavras")
if not (plugin / "LICENSE").is_file():
    erros.append("LICENSE ausente no plugin")

# Checagem conservadora dos pacotes da Rica baseada no checklist e no feedback
# do diretório do Claude. O portal ainda executa suas próprias verificações.
regras_texto = {
    "URL, domínio ou link fora dos campos de configuração": re.compile(
        r"(?i)\b(?:https?|wss?|ftp|file|mailto):|\b(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]*\b"
        r"|\]\s*(?:\(|\[)|^\s*\[[^]]+\]:|<\s*(?:a|img)\b"
    ),
    "comando, download ou instalação": re.compile(
        r"(?i)(?:^|\x60)\s*(?:\$\s+)?(?:/(?:mcp|plugin)\b|(?:codex|claude)\s+(?:mcp|plugin)\b|"
        r"git\s+clone\b|(?:sh|bash|zsh|pwsh|powershell|curl|wget|node|python[23]?)\s+\S)"
        r"|\b(?:npm|npx|pnpm|bunx|yarn|uvx|pipx)\b|\b(?:pip|brew)\s+install\b|!\s*\x60"
    ),
    "variável, arquivo de configuração ou opções de execução": re.compile(
        r"\$(?:\{|\(|[A-Za-z_][A-Za-z0-9_]*)|(?i:\.mcp\.json|\.codex-plugin|\.claude-plugin|"
        r"\.env\b|\.npmrc\b|CLAUDE\.md|AGENTS\.md|--allowedTools\b|--dangerously-skip-permissions\b|"
        r"\bSessionStart\b|^\s*allowed-tools\s*:)"
    ),
    "comentário HTML, texto codificado ou caractere invisível": re.compile(
        r"<!--|&#(?:[0-9]+|[xX][0-9a-fA-F]+);|[\x00-\x08\x0b-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]"
    ),
    "exemplo numérico que pode ser interpretado como endereço": re.compile(r"\b\d{1,3}(?:\.\d{3})+,\d{2}\b"),
}

def conferir_texto(texto, origem):
    for numero, linha in enumerate(texto.split("\n"), start=1):
        for motivo, padrao in regras_texto.items():
            if padrao.search(linha):
                erros.append(f"{origem}:{numero}: {motivo}")

def conferir_url(url, campo):
    try:
        partes = urlsplit(url)
        if (partes.scheme == "https" and partes.hostname and partes.username is None
                and not partes.query and not partes.fragment and not re.search(r"\s", url)):
            return
    except (TypeError, ValueError):
        pass
    erros.append(f"{campo}: informe uma URL HTTPS direta, sem credenciais, parâmetros ou fragmento")

links_manifesto = {("homepage",), ("privacyPolicyUrl",), ("repository",), ("author", "url")}

def conferir_manifesto(valor, campos=()):
    if isinstance(valor, dict):
        for chave, item in valor.items():
            conferir_manifesto(item, (*campos, chave))
    elif isinstance(valor, list):
        for indice, item in enumerate(valor):
            conferir_manifesto(item, (*campos, str(indice)))
    elif isinstance(valor, str):
        origem = f"manifesto ({'.'.join(campos)})"
        if campos in links_manifesto:
            conferir_url(valor, origem)
        else:
            conferir_texto(valor, origem)

conferir_manifesto(claude)
for campo in ("homepage", "privacyPolicyUrl", "repository"):
    if not claude.get(campo):
        erros.append(f"manifesto do Claude sem {campo}")
if isinstance(url_c, str):
    conferir_url(url_c, "conector do Claude")

nomes = set()
arquivos = 0
for caminho in sorted(plugin.rglob("*")):
    relativo = caminho.relative_to(plugin)
    nome = caminho.name
    normalizado = relativo.as_posix().casefold()
    if normalizado in nomes or re.search(r'[<>:"/\\|?*]|[. ]$', nome) or re.fullmatch(
        r"(?i:con|prn|aux|nul|com[1-9]|lpt[1-9])", nome.split(".")[0]
    ):
        erros.append(f"{relativo}: nome de arquivo incompatível ou duplicado")
    nomes.add(normalizado)
    if nome.casefold() in {".ds_store", "thumbs.db", "desktop.ini", "__macosx"} or nome.startswith("._"):
        erros.append(f"{relativo}: arquivo de sistema")
    if caminho.is_symlink():
        erros.append(f"{relativo}: link simbólico dentro do pacote")
        continue
    if caminho.is_dir():
        continue
    arquivos += 1
    if caminho.stat().st_size > 256 * 1024:
        erros.append(f"{relativo}: arquivo acima de 256 KiB")
        continue
    if relativo.as_posix() in {".claude-plugin/plugin.json", ".mcp.json"}:
        continue
    if caminho.suffix.lower() not in {".md", ".txt"} and relativo.as_posix() != "LICENSE":
        erros.append(f"{relativo}: o pacote do Claude da Rica contém apenas texto e os dois JSONs de configuração")
        continue
    try:
        conferir_texto(caminho.read_text(encoding="utf-8"), relativo)
    except UnicodeDecodeError:
        erros.append(f"{relativo}: texto precisa estar em UTF-8")

if arquivos > 512:
    erros.append("o pacote do Claude passa de 512 arquivos")

if erros:
    print("\n".join("✗ " + e for e in erros)); sys.exit(1)
print(f"✔ manifestos, conector e {len(skills)} skills conferidos")
PY

# A validação usa a versão atual do Claude Code, que conhece os campos mais
# novos do manifesto (displayName, privacyPolicyUrl). O portal valida o diretório.
if command -v npx >/dev/null 2>&1; then
  npx -y @anthropic-ai/claude-code@latest plugin validate "$plugin"
  npx -y @anthropic-ai/claude-code@latest plugin validate "$raiz"
fi
