# Trainer white label

Trainer de poker em versão white label: a mesma base de treino, com a identidade de cada cliente (tenant).

## Estrutura

```
tenants/
  clube-da-luta/     primeiro cliente
    index.html       protótipo jogável do Torneio Early Game (all-in de 2bb)
    config.js        configuração pública do login (URL, chave publishable e id do clube)
supabase/
  001_login_perfis_resultados.sql   perfis e resultados do Clube da Luta
  002_aprovacao_membros.sql         clubes, membros e aprovação (vale para todos os tenants)
```

Cada cliente novo ganha a própria pasta em `tenants/<nome-do-cliente>/`.

## Clube da Luta

- Login com Google e Discord pelo Supabase Auth (projeto `trainer-prototipos`, schema `clube_luta`).
- Qualquer pessoa faz login, mas entra como **pendente**. O admin do clube aprova ou recusa pelo **Painel do admin** do próprio app, sem mexer no Supabase.
- Só membro aprovado joga o torneio, vê o ranking e usa o treino livre. O banco confere isso nas funções.
- A pontuação é calculada no banco, uma tentativa por jogador.
- `config.js` só tem dados públicos. Os client secrets do Google e do Discord ficam apenas no painel do Supabase, nunca no repositório.

Para o login funcionar, o endereço onde o site for publicado precisa estar em Supabase > Authentication > URL Configuration (Site URL e Redirect URLs).

## Acesso por clube

- `trainer.clubes`: um registro por tenant (`clube-da-luta` é o primeiro).
- `trainer.membros`: um registro por pessoa em cada clube, com `status` (pendente, aprovado, recusado) e `papel` (admin, jogador).
- Funções: `tw_entrar` (pede acesso no login), `tw_membros` e `tw_decidir` (só para admin do clube). Um admin não muda o próprio acesso, para o clube nunca ficar sem admin.
- O primeiro admin de cada clube é definido direto no banco, uma única vez.
