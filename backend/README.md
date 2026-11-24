# Lembretes de jogo e mensalidade — ativação do servidor

## Estado da entrega

Tela Lembretes, agenda, service worker, dispatcher e cron implementados. O projeto Supabase foi restaurado e voltou a responder; o grupo e a conta existentes foram preservados. A migração 202611240003 foi aplicada com sucesso no SQL Editor em 24/11/2026. SMTP Gmail e Site URL foram configurados durante a validação. A Edge Function de push, as chaves VAPID e o cron ainda não foram ativados no projeto real; nenhum push remoto foi enviado. A interface mostra essa pendência.

## Regras

- O administrador escolhe dias da semana (domingo=0), horário da partida, hora do aviso e fuso. Padrão: America/Cuiaba, 09h, sem dias pré-selecionados no grupo real.
- Jogo: aviso no dia de calendário anterior, na hora configurada. Não significa exatamente 24 horas antes.
- Mensalidade: aviso um dia antes do vencimento do mês seguinte à data local atual, somente se o atleta vinculado ainda não pagou a competência. Vencimentos inexistentes são limitados ao último dia do mês.
- Horários usam o fuso do grupo, independentemente do fuso do servidor ou do celular. O cron verifica a cada 15 minutos, com atraso possível em caso de indisponibilidade.
- Administradores e jogadores inscritos recebem o aviso de jogo; a cobrança vai somente ao membro vinculado ao atleta com mensalidade em aberto. Atletas apenas cadastrados manualmente, sem conta/dispositivo, não podem receber push.
- Agenda fica em tabela separada do documento Android para não ser apagada por um salvamento do aplicativo antigo.
- Leases de cinco minutos e até quatro tentativas. Uma entrega confirmada não é reenviada ao mesmo endpoint. Falhas ambíguas de rede podem repetir um push; a tag estável evita múltiplos cartões visíveis. Endpoints expirados (404/410) são removidos.
- As notificações não contêm valores financeiros ou documentos. A infraestrutura do navegador recebe o envelope Web Push criptografado. Cada usuário precisa autorizar seu próprio aparelho.

## Ativar após recuperar o projeto

1. Confirmar que o projeto existente foi recuperado e contém as migrações 202611080001 e 202611080002. Não criar outro banco nem reaplicá-las para contornar a falha de DNS. No CLI, reconciliar essas versões aplicadas manualmente antes de usar db push, conforme o README do Android.
2. Aplicar somente 202611240003_reminders.sql por SQL Editor autorizado ou migração CLI. O arquivo não altera a versão anterior do documento nem liga agendamentos automaticamente.
3. Gerar um par VAPID usando a biblioteca web-push e um segredo aleatório de pelo menos 32 bytes para o dispatcher. Guardar a chave privada e o segredo apenas no ambiente privado do servidor, nunca em dist, Git, argumentos de shell ou mensagens. Nenhum par foi gerado nesta entrega.
4. Cadastrar secrets da função: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY e REMINDER_CRON_SECRET. SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY são fornecidos pelo runtime Supabase. Publicar reminder-dispatch a partir desta pasta backend. A função está com verify_jwt=false, mas rejeita pedidos sem X-Reminder-Secret válido antes de consultar qualquer dado.
5. Pelo SQL Editor do proprietário, inserir a configuração privada usando a chave pública real. O único valor publicável é a chave VAPID pública:

```sql
insert into app_private.fc_push_config(singleton,public_key,enabled,site_url)
values(true,'CHAVE_VAPID_PUBLICA_REAL',true,'https://futuro-fc-web.tartdecor.chatgpt.site')
on conflict(singleton) do update set public_key=excluded.public_key,enabled=excluded.enabled,site_url=excluded.site_url;
```

6. Criar no Supabase Vault os secrets futurofc_project_url (URL HTTPS do projeto) e futurofc_reminder_cron_secret (o mesmo segredo privado do dispatcher). Testar uma chamada autorizada de reminder-dispatch sem expor o segredo em logs. Só então aplicar setup-reminder-cron.sql. O nome fixo do job evita cadastrar vários agendamentos equivalentes.
7. Em uma conta de teste real, abrir Lembretes, salvar dias/horário e ativar notificações pelo botão. Confirmar uma entrega pelo dispatcher e pelo sistema do aparelho com o site fechado. Não usar somente o botão Testar notificação como prova de envio remoto: ele verifica apenas a exibição local.
8. Confirmar opt-out, encerramento de sessão, pagamento lançado antes do aviso, grupo diferente, dias de domingo/segunda, virada do mês e iPhone instalado na Tela de Início. Só declarar notificações operacionais depois dessa verificação.

## Testes

Execute npm test na raiz web para 14 testes de domínio/calendário. Para o banco: node tests/reminders-database.mjs CAMINHO_PARA_PGLITE_DIST_INDEX_JS. O teste usa apenas dados fictícios em memória: controle admin/jogador, isolamento de inscrições, provedor inválido, envio devido de jogo/mensalidade, lease, deduplicação, pagamento e cancelamento da inscrição. A compilação estática TypeScript do dispatcher foi validada, mas o runtime Deno/web-push e o cron reais ainda dependem da implantação.

Referências: https://supabase.com/docs/guides/functions/schedule-functions e https://developer.mozilla.org/en-US/docs/Web/API/PushManager/subscribe
