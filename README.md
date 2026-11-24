# Futuro FC Web

Versão web responsiva do aplicativo Android, em português, com o mesmo contrato de dados e RPCs do Supabase. Código estático em dist; sem build obrigatório. Inicie com node server.mjs e abra http://127.0.0.1:4173. Testes: npm test.

## Funcionalidades

- Login/cadastro por e-mail e senha, seleção/criação de grupo e entrada de jogador por convite.
- Administração de atletas sem senha, níveis 1–5, goleiros manuais, presença e sequência de chegada.
- Sorteio com diferença mínima de nível, quantidade de linha mais goleiro, cores, tempos e vantagem do empate. Vencedor do primeiro jogo permanece; após duas partidas consecutivas, a equipe sai. Equipes atuais e próximas visíveis aos jogadores.
- QR de presença por câmera ou imagem. O QR registra chegada; o administrador inclui o atleta na fila de jogo, assim como no Android.
- Mensalidades por competência, filtros, comprovantes privados PDF/JPG/PNG, confirmação, recusa e estorno com lançamento no caixa.
- Leitura de imagem/PDF no navegador, comparação de valor, data, destinatário, possível agendamento e hash duplicado. PDF: primeira página. A leitura não comprova liquidação nem autentica documento. Aprovação é manual.
- Caixa, abertura, aluguel do campo, equipamentos, outras entradas/saídas e estornos preservando histórico.
- Demonstração separada dos dados reais, com 15 jogadores de linha e 2 goleiros, azul vencedor do primeiro jogo e alternância entre administrador e jogador.

## Dados e acesso

Usa o projeto existente mhlabmqrzbahqkpkdqfn e somente sua chave publishable pública em dist/api.js. Nenhuma chave de servidor ou senha do banco está no código. Reutiliza as duas migrações já aplicadas no projeto Android; não reaplicá-las. O servidor limita o grupo por proprietário, verifica associação/role, protege comprovantes e bloqueia escrita administrativa depois de 720 horas sem assinatura válida.

Sessão de login fica no sessionStorage da aba; a senha não é armazenada pela aplicação. A demonstração é só memória e não envia alterações ao Supabase. O site é publicado inicialmente com acesso privado pelo Sites; a liberação para visitantes externos é uma etapa separada, solicitada pelo proprietário.

O endpoint do Supabase retornou erro DNS em 24/11/2026. O painel exigia novo login, portanto não foi possível determinar se o projeto está pausado, removido ou alterado. O proprietário deve verificar o projeto antes de testar login/grupos reais. Não foram recriados usuários nem alteradas permissões para contornar o problema.

## Limitações de publicação

Google, exclusão de conta e cobrança continuam pendentes da integração anterior. Não há contratação nem cobrança automática na web. É necessário adaptar a cobrança à web antes de oferecer uma assinatura; Play Billing não foi portado como checkout web. SMTP de produção continua necessário para cadastro aberto. O período gratuito existente não é reiniciado pela conversão.

Câmera exige HTTPS e autorização do usuário. Leitura OCR baixa worker/WASM/idioma do Tesseract via CDN; processamento do documento ocorre no navegador. Fontes vêm do Google Fonts. QR, decodificador e PDF.js estão empacotados localmente em dist/vendor.js e pdf.worker.min.mjs, com avisos de licença.

## Verificação

## Atualização: agenda e notificações

A tela Lembretes permite ao administrador escolher dias da semana, horário da partida e horário/fuso dos avisos. Jogadores podem consultar a agenda e autorizar notificações no próprio dispositivo. Foi preparado envio Web Push um dia antes do jogo e da mensalidade em aberto, incluindo service worker, migração, dispatcher e cron. A ativação no servidor ainda está pendente porque o projeto Supabase não responde. Consulte backend/README.md. São agora 14 testes de domínio/calendário aprovados, além da validação SQL de agenda/inscrições/fila. Nenhum aviso remoto foi enviado nesta entrega.

## Verificação da conversão inicial

Sete testes de domínio aprovados: 15 chegadas, rodízio de A/B, sorteio por nível, goleiro/duplicação de presença, recebimento/estorno/caixa, exportação sem credenciais e leitura textual de comprovante. Sintaxe JavaScript validada. No navegador: cadastro e busca, chegada/fila, despesa, geração de QR, área do jogador, versão desktop e dimensões de celular. Integração autenticada com servidor real não testada nesta conversão devido à indisponibilidade do endpoint; câmera, upload e OCR reais dependem do teste com conta e comprovante do proprietário.

## Simulação de 20 atletas

Abra /?simulacao=20-empate para uma partida fictícia já em andamento: 18 jogadores de linha, dois goleiros, seis na linha por time, primeiro jogo empatado em 0 × 0 com vantagem da equipe azul, que fica no segundo e sai no terceiro. O cronômetro começa com 5min30s restantes na segunda partida. Todos os dados são criados apenas na memória da aba; nenhum grupo real é alterado. Recarregar reinicia a simulação.

## Confirmação e recuperação de senha

O cadastro exige Senha e Confirmar senha iguais, de 8 a 128 caracteres. A tela de entrada oferece Esqueci minha senha, com resposta genérica de envio para não revelar a existência da conta. O link do Supabase retorna ao Site URL publicado e abre uma tela de Nova senha e Confirmar nova senha. O token do link é validado com Supabase Auth antes de permitir a redefinição; a sessão de recuperação é separada da sessão normal, os tokens são removidos da URL e o usuário precisa entrar novamente após salvar.

Alterar senha também fica disponível nos cabeçalhos de Meus grupos e da área logada. Esse fluxo exige a senha atual correta antes de atualizar a credencial. Senhas não são persistidas no navegador. O SMTP Gmail e o Site URL foram configurados no painel pelo proprietário durante a validação; a entrega do e-mail e a troca de senha reais ainda devem ser verificadas por ele. Nenhuma senha real foi alterada pelos testes automatizados.

Validação dessa atualização: testes de política/API com requisições simuladas e testes DOM isolados dos formulários, sem criar usuários nem enviar e-mails. Testes DOM: node tests/auth-ui.dom.mjs CAMINHO_ABSOLUTO_PARA_JSDOM_LIB_API_JS. A suíte padrão roda com npm test.
