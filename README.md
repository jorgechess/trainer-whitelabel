# Trainer white label

Trainer de poker em versão white label: a mesma base de treino, com a identidade de cada cliente (tenant).

## Estrutura

```
tenants/
  clube-da-luta/     primeiro cliente
    index.html       protótipo jogável do Torneio Early Game (all-in de 2bb)
    config.js        configuração pública do login (URL e chave publishable do Supabase)
```

Cada cliente novo ganha a própria pasta em `tenants/<nome-do-cliente>/`.

## Clube da Luta

- Login com Google e Discord pelo Supabase Auth (projeto `trainer-prototipos`, schema `clube_luta`).
- O torneio vale ranking e exige login; o treino livre funciona sem conta.
- A pontuação é calculada no banco, uma tentativa por jogador.
- `config.js` só tem dados públicos. Os client secrets do Google e do Discord ficam apenas no painel do Supabase, nunca no repositório.

Para o login funcionar, o endereço onde o site for publicado precisa estar em Supabase > Authentication > URL Configuration (Site URL e Redirect URLs).
