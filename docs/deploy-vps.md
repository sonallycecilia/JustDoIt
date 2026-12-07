# Deploy do backend na VPS

O workflow `Deploy VPS` implanta os quatro serviços Spring Boot depois que o
workflow `Qualidade` conclui com sucesso no `main`. Também é possível iniciar um
deploy manual pela interface do GitHub, escolhendo um commit, tag ou branch.

## Fluxo

1. O workflow baixa exatamente o commit aprovado pela qualidade.
2. As versões das migrations Flyway são verificadas para impedir duplicatas.
3. O Gradle gera os quatro JARs executáveis.
4. Um pacote com a revisão é mantido como artifact por 14 dias.
5. O pacote é enviado para a VPS por SSH.
6. A VPS cria e valida um dump do MySQL em `/opt/justdoit/backups`.
7. A VPS cria `/opt/justdoit/releases/<commit>` e atualiza o link `current`.
8. Cada serviço é reiniciado e validado em `/actuator/health`.
9. Se qualquer serviço falhar, os links voltam para a release anterior e os
   quatro serviços são reiniciados novamente.

O arquivo `/opt/justdoit/.env` e o Redis não são substituídos durante o deploy.
O banco pode receber migrations Flyway durante a inicialização, por isso o dump
pré-deploy é obrigatório e o processo para antes de reiniciar os serviços caso o
backup não possa ser criado ou validado.

## Preparação única da VPS

A VPS precisa ter Java 21, `curl`, `tar`, Nginx, Docker com Compose e MySQL em
execução. O Redis está provisionado pelo Compose, mas o código atual não o usa;
ele não é pré-requisito funcional dos quatro serviços. O usuário de deploy deve
ser o mesmo configurado nas unidades `systemd` (atualmente `ubuntu`).

```bash
sudo mkdir -p /opt/justdoit/releases /opt/justdoit/backups
sudo chown -R ubuntu:ubuntu /opt/justdoit

sudo install -m 0644 infra/justdoit-auth.service /etc/systemd/system/
sudo install -m 0644 infra/justdoit-task.service /etc/systemd/system/
sudo install -m 0644 infra/justdoit-schedule.service /etc/systemd/system/
sudo install -m 0644 infra/justdoit-notification.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable justdoit-auth justdoit-task justdoit-schedule justdoit-notification
```

Mantenha `/opt/justdoit/.env` apenas na VPS, legível pelo usuário dos serviços e
fora do Git. Antes do primeiro deploy, confirme que ele contém todas as variáveis
exigidas pelas aplicações, incluindo `SPRING_DATASOURCE_PASSWORD`, `JWT_SECRET`,
`CORS_ALLOWED_ORIGINS` e `INTERNAL_API_TOKEN` quando aplicável.

O usuário de deploy precisa executar apenas os seguintes comandos privilegiados
sem senha. Crie a regra com `sudo visudo -f /etc/sudoers.d/justdoit-deploy`:

```sudoers
ubuntu ALL=(root) NOPASSWD: /usr/bin/systemctl restart justdoit-auth.service
ubuntu ALL=(root) NOPASSWD: /usr/bin/systemctl restart justdoit-task.service
ubuntu ALL=(root) NOPASSWD: /usr/bin/systemctl restart justdoit-schedule.service
ubuntu ALL=(root) NOPASSWD: /usr/bin/systemctl restart justdoit-notification.service
ubuntu ALL=(root) NOPASSWD: /usr/bin/journalctl -u justdoit-auth.service -n 80 --no-pager
ubuntu ALL=(root) NOPASSWD: /usr/bin/journalctl -u justdoit-task.service -n 80 --no-pager
ubuntu ALL=(root) NOPASSWD: /usr/bin/journalctl -u justdoit-schedule.service -n 80 --no-pager
ubuntu ALL=(root) NOPASSWD: /usr/bin/journalctl -u justdoit-notification.service -n 80 --no-pager
```

Confirme os caminhos reais com `command -v systemctl` e `command -v journalctl`
antes de salvar a regra.

## Endereço público, Nginx e certificado de IP

A API é publicada sem domínio, direto no IP da VPS e sob um prefixo de caminho:

- API: `https://137.131.139.107/justdoit`
- Frontend (GitHub Pages): `https://sonallycecilia.github.io/JustDoIt/`

`infra/nginx.conf` define três servers:

1. **Interno** em `127.0.0.1:8090`, sem SSL, com o roteamento por caminho para
   os quatro serviços (8080–8083). Só escuta em loopback.
2. **Público HTTP** (`listen 80`): atende `/.well-known/acme-challenge/` a partir
   de `/var/www/certbot` e redireciona o restante para HTTPS.
3. **Público HTTPS** (`listen 443 ssl`, `server_name 137.131.139.107`): aplica os
   security headers e encaminha `/justdoit/` para o server interno, removendo o
   prefixo e enviando `X-Forwarded-Prefix: /justdoit`. O bloco `/docmed/`
   (porta 8091) fica comentado até esse app existir.

```bash
sudo install -m 0644 infra/nginx.conf /etc/nginx/sites-available/justdoit
sudo ln -sf /etc/nginx/sites-available/justdoit /etc/nginx/sites-enabled/justdoit
sudo mkdir -p /var/www/certbot
sudo nginx -t && sudo systemctl reload nginx
```

### Certificado Let's Encrypt para o IP

Certificados para endereço IP exigem o perfil `shortlived` (validade de poucos
dias) e o Certbot **5.4 ou superior**. A versão do `apt` costuma ser antiga, então
instale pelo snap:

```bash
sudo apt-get remove -y certbot          # se houver a versão do apt
sudo snap install --classic certbot
sudo ln -sf /snap/bin/certbot /usr/bin/certbot
certbot --version                        # deve ser >= 5.4
```

Emissão inicial pelo webroot (o server HTTP precisa estar no ar servindo
`/var/www/certbot`). Na primeira emissão o server 443 ainda não tem certificado:
comente-o temporariamente, recarregue o Nginx, emita e depois restaure-o.

```bash
sudo certbot certonly \
  --preferred-profile shortlived \
  --webroot --webroot-path /var/www/certbot \
  --ip-address 137.131.139.107 \
  --deploy-hook "systemctl reload nginx"
```

O certificado fica em `/etc/letsencrypt/live/137.131.139.107/`. O timer do snap
(`snap.certbot.renew.timer`) renova automaticamente e o `--deploy-hook` salvo na
configuração de renovação recarrega o Nginx a cada certificado novo. Como a
validade é curta, verifique periodicamente:

```bash
sudo certbot renew --dry-run
systemctl list-timers | grep certbot
```

Se `/etc/letsencrypt/options-ssl-nginx.conf` ou `ssl-dhparams.pem` não existirem
(eles são criados pelo plugin nginx do Certbot), copie-os do pacote do Certbot ou
remova as duas linhas `include`/`ssl_dhparam` do server 443.

### CORS

O frontend roda em outra origem, então `/opt/justdoit/.env` deve conter:

```dotenv
CORS_ALLOWED_ORIGINS=https://sonallycecilia.github.io
PUBLIC_TASK_API_URL=https://137.131.139.107/justdoit
```

A origem é só esquema + host, **sem** o caminho `/JustDoIt/` e sem barra final.
`PUBLIC_TASK_API_URL` inclui o prefixo `/justdoit`, porque o task-service o usa
para montar links públicos de download das exportações.

## Environment e secrets no GitHub

Crie o environment `production`. Se desejar aprovação humana antes de cada
deploy, configure required reviewers nesse environment.

Cadastre estes secrets no environment:

| Secret | Conteúdo |
|---|---|
| `VPS_HOST` | Host ou IP da VPS |
| `VPS_USER` | Usuário SSH, normalmente `ubuntu` |
| `VPS_SSH_PRIVATE_KEY` | Chave privada exclusiva do GitHub Actions |
| `VPS_KNOWN_HOSTS` | Linha validada da chave pública SSH da VPS |

As variáveis abaixo são opcionais:

| Variable | Padrão | Uso |
|---|---:|---|
| `VPS_SSH_PORT` | `22` | Porta do SSH |
| `VPS_APP_DIR` | `/opt/justdoit` | Diretório das releases |

Não desative a verificação de host SSH. Obtenha `VPS_KNOWN_HOSTS` por um canal
confiável; para uma porta diferente de 22, a entrada deve identificar
`[host]:porta`.

## Primeiro deploy e operação

No primeiro deploy versionado, o script preserva os quatro JARs antigos, caso
existam, em uma release `pre-deploy-*`. Releases posteriores usam o destino do
link `current` como rollback.

Para implantar manualmente, abra **Actions → Deploy VPS → Run workflow**. O
environment `production` ainda aplica suas regras de aprovação.

Depois do deploy, confira:

```bash
readlink -f /opt/justdoit/current
systemctl status justdoit-auth justdoit-task justdoit-schedule justdoit-notification
curl --fail http://127.0.0.1:8080/actuator/health
curl --fail http://127.0.0.1:8081/actuator/health
curl --fail http://127.0.0.1:8082/actuator/health
curl --fail http://127.0.0.1:8083/actuator/health
curl -sS -o /dev/null -w '%{http_code}\n' https://137.131.139.107/justdoit/auth/me   # 401/403 sem token = proxy ok
```

## Migrações

O deploy inicia as aplicações, que executam Flyway. Migrações já aplicadas nunca
devem ser removidas, renomeadas ou alteradas. Mudanças de schema devem ser
retrocompatíveis com a release anterior, pois rollback de aplicação não desfaz o
banco automaticamente. O dump em `/opt/justdoit/backups` permite uma restauração
manual se uma migration MySQL parcialmente aplicada exigir recuperação; ele não é
restaurado automaticamente para evitar apagar gravações legítimas feitas após o
backup.
