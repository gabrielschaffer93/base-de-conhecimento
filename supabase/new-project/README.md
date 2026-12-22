# Migração para um novo projeto Supabase

Passo a passo para levar a Base de Conhecimento para um projeto Supabase novo
**sem perder conteúdo**: posts, categorias, tags, mídia, usuários (com as
senhas atuais), feedbacks e métricas.

| Arquivo | Quando usar |
|---------|-------------|
| `01_schema.sql` | No projeto **novo**, antes de importar os dados. Cria tabelas, funções, RLS e buckets. |
| `03_verify_migration.sql` | Nos **dois** projetos. Prova que todo o conteúdo chegou: compara quantidade e conteúdo de cada tabela e do Storage. |
| `02_rewrite_storage_urls.sql` | No projeto **novo**, depois de copiar os arquivos. Troca o endereço antigo das imagens pelo novo. |
| `../migrations/20261222000000_egress_optimizations.sql` | Não é desta migração: aplica as otimizações no projeto **atual**, sem migrar. |
| `../../scripts/migrate-storage.ts` | Copia os arquivos do Storage (imagens e vídeos) do projeto antigo para o novo. |

> **O app novo depende do `01_schema.sql`.** O código desta versão usa colunas e
> funções que só existem depois dele. Faça o deploy do front-end só depois do
> passo 6.

## Antes de começar

- **Projeto antigo restrito:** com o plano estourado, a API e o Storage podem
  responder com erro 402. Teste o passo 3. Se falhar, há duas saídas: esperar a
  virada do ciclo de cobrança, ou subir o projeto antigo para o Pro por um dia
  (cobrança proporcional), migrar e voltar para o Free.
- **Ferramentas:** `pg_dump` e `psql` 17 (cliente PostgreSQL) e a Supabase CLI
  (só para as Edge Functions). Instalação só das ferramentas de linha de comando:
  `winget install -e --id PostgreSQL.PostgreSQL.17 --override "--mode unattended --disable-components server,pgAdmin,stackbuilder"`
- **Chaves:** em cada projeto, *Project Settings → API* tem a URL, a `anon key`
  e a `service_role key`. *Project Settings → Database → Connection string*
  tem a URL de conexão (use a do **Session pooler**, porta 5432).
  Nunca coloque a `service_role key` no front-end nem em commits.

## Passo a passo

### 0. Inventário do projeto antigo
No *SQL Editor* do projeto **antigo**, rode a última consulta do
`03_verify_migration.sql` (inventário). Ela lista todas as tabelas e buckets
que existem lá. Se aparecer algo fora da lista esperada (criado direto pelo
painel), avise antes de seguir, para incluir na migração.

Rode também a consulta principal do mesmo arquivo e **salve o resultado**
(copie ou baixe em CSV): é a referência para a conferência final.

### 1. Criar o projeto novo
No painel do Supabase, crie o projeto (região `South America (São Paulo)`).
Anote o *project ref* (o subdomínio de `https://<ref>.supabase.co`).

### 2. Criar a estrutura
No projeto novo, abra *SQL Editor*, cole todo o `01_schema.sql` e rode.

### 3. Exportar os dados do projeto antigo
Só dados (a estrutura já veio do passo 2): todas as tabelas de `public` e os
usuários (`auth.users` e `auth.identities`, com o hash da senha — todos entram
com a mesma senha de hoje). Use a connection string do **Session pooler**:

```powershell
& "C:\Program Files\PostgreSQL\17\bin\pg_dump.exe" --dbname "<connection string do projeto ANTIGO>" --data-only --no-owner --no-privileges -t "public.*" -t auth.users -t auth.identities -f data.sql
```

Guarde o `data.sql` fora do repositório; ele contém dados pessoais.

### 4. Importar no projeto novo
`session_replication_role = replica` desliga triggers e checagens de chave
durante a carga (não cria perfis duplicados nem depende da ordem das tabelas):

```powershell
& "C:\Program Files\PostgreSQL\17\bin\psql.exe" --single-transaction --variable ON_ERROR_STOP=1 --command "SET session_replication_role = replica" --file data.sql --dbname "<connection string do projeto NOVO>"
```

`--single-transaction` desfaz tudo em caso de erro: é seguro rodar de novo.

Depois, no *SQL Editor* do projeto novo, calcule os campos dos cards:

```sql
SELECT public.refresh_post_derived_fields();
```

### 5. Copiar os arquivos do Storage

```powershell
$env:OLD_SUPABASE_URL="https://<old-ref>.supabase.co"
$env:OLD_SUPABASE_SERVICE_ROLE_KEY="<service_role do antigo>"
$env:NEW_SUPABASE_URL="https://<new-ref>.supabase.co"
$env:NEW_SUPABASE_SERVICE_ROLE_KEY="<service_role do novo>"
npm run migrate:storage
```

O script pode ser rodado de novo: ele pula o que já foi copiado e lista no
final o que falhou.

### 6. Trocar o endereço das imagens
Abra `02_rewrite_storage_urls.sql`, troque `OLD_PROJECT_REF` e
`NEW_PROJECT_REF`, rode o `SELECT` de prévia e depois a transação.

### 7. Configurar Auth no projeto novo
Em *Authentication*:
- **URL Configuration:** *Site URL* = endereço público do site; em *Redirect
  URLs*, adicione `https://<seu-dominio>/admin/reset-password` (e
  `http://localhost:5173/admin/reset-password` para desenvolvimento).
- **SMTP** e **Email Templates:** copie do projeto antigo, se estavam
  personalizados.

### 8. Edge Functions
```powershell
supabase functions deploy admin-reset-password improve-content --project-ref <new-ref>
```
```powershell
supabase secrets set --project-ref <new-ref> BIFROST_API_KEY=<chave> BIFROST_BASE_URL=<url> BIFROST_MODEL=<modelo> BIFROST_MAX_TOKENS=<n>
```
(`SUPABASE_URL`, `SUPABASE_ANON_KEY` e `SUPABASE_SERVICE_ROLE_KEY` já existem
automaticamente nas funções.)

### 9. Apontar o app para o projeto novo
- `.env` local: `VITE_SUPABASE_URL` e `VITE_SUPABASE_ANON_KEY` do projeto novo.
- Hospedagem: as mesmas duas variáveis, depois **rebuild e deploy** (o Vite
  embute as variáveis no build).
- GitHub → *Settings → Secrets and variables → Actions*: atualize
  `SUPABASE_URL` e `SUPABASE_ANON_KEY` usados pelo workflow
  `supabase-keepalive.yml`.

### 10. Conferir que todo o conteúdo veio
Rode a consulta principal do `03_verify_migration.sql` no projeto **novo** e
compare com o resultado salvo no passo 0. Todas as linhas (`total` e
`fingerprint`) precisam ser iguais. Se alguma diferir, não apague o projeto
antigo: refaça o passo correspondente (dados: passo 4; arquivos: passo 5).

Depois, confira no navegador:
- Home, busca (incluindo os filtros Vídeos e Tutoriais), página de categoria e
  um artigo com imagens.
- Login no admin com um usuário existente, editar e publicar um post, subir uma
  imagem, ver o dashboard.
- Na prévia do passo 6, todos os contadores devem dar 0 depois da troca.

Só pause ou apague o projeto antigo depois que a comparação bater 100% e as
telas estiverem funcionando. Guarde o `data.sql` em local seguro por um tempo,
como backup.

## O que mudou para reduzir a saída de dados

- **Listas sem o corpo do post:** home, busca, categorias, relacionados e o
  admin buscam só as colunas do card. O `content` só é baixado na página do
  artigo e no editor.
- **Campos dos cards calculados no banco:** imagem do card, tempo de leitura e
  as marcações "Vídeo"/"Tutorial" são gravados pelo trigger
  `posts_derived_fields`. Os filtros Vídeos/Tutoriais da busca deixaram de
  baixar até 1.000 posts.
- **Contagens prontas:** `get_public_taxonomy_counts`,
  `get_admin_dashboard_stats` e `get_dashboard_analytics` devolvem poucos KB em
  vez de tabelas inteiras.
- **Cache no navegador:** leituras repetidas durante a navegação são
  reaproveitadas por 5 minutos. Qualquer edição no admin limpa o cache.
- **Imagens:** novos uploads são convertidos para WebP (até 1920 px) e ficam em
  cache por 1 ano; as imagens dos artigos carregam só quando aparecem na tela.
- **Segurança:** o `anon` não escreve mais direto nas tabelas (as policies
  antigas de "admin sem login" foram removidas).
