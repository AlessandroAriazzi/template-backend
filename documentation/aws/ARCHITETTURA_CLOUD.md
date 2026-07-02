# Architettura Cloud — Amazon Web Services

> Documento tecnico di architettura. Descrive l'infrastruttura cloud su cui è erogato il
> backend, i componenti gestiti, i flussi dati, il modello di sicurezza, la continuità operativa
> e i driver di costo. Destinato a stakeholder tecnici e al cliente finale.

---

## 1. Sintesi esecutiva

Il backend è erogato su **Amazon Web Services** con un'architettura a **container gestiti**: il
compute gira su **ECS Fargate** (serverless container, nessuna EC2 da amministrare) dietro un
**Application Load Balancer**, il database è **Amazon RDS for PostgreSQL** (gestito, con Multi-AZ
in produzione), l'autenticazione è delegata ad **Amazon Cognito**. Patching del sistema
operativo, scaling e disponibilità sono a carico della piattaforma.

L'ambiente è replicato su ambienti (account/stack) separati — **development** e **production** —
con isolamento di risorse e configurazioni di sicurezza differenziate.

---

## 2. Diagramma logico

```
                        ┌──────────────────────────────────────────────────┐
   Client web/mobile    │                      AWS                          │
        │               │                                                  │
        │  HTTPS         │   ┌─────────┐    ┌──────────────┐   ┌─────────┐  │
        ├───────────────────▶│   ALB   │───▶│ ECS Fargate  │──▶│   RDS   │  │
        │  Bearer JWT    │   │ (HTTPS) │    │  (backend)   │SQL│ Postgres│  │
        │               │   └─────────┘    └──────┬───────┘   │(private)│  │
        │               │                         │           └─────────┘  │
        │  verifica      │            legge segreti│                        │
        │  token         │                         ▼                        │
        │               │   ┌──────────┐    ┌──────────────────┐           │
        └───────────────────│ Cognito  │    │ Secrets Manager  │           │
     verifica JWKS       │   └──────────┘    └──────────────────┘           │
                         │   ECR · CodeBuild · CloudWatch · VPC             │
                         └──────────────────────────────────────────────────┘
```

---

## 3. Inventario componenti

| Componente | Servizio AWS | Ruolo |
|---|---|---|
| Bilanciatore | **Application Load Balancer (ALB)** | Punto d'ingresso HTTPS; instrada verso i task; health check |
| Compute applicativo | **ECS Fargate** | Esegue i container del backend senza gestire server; scaling per numero di task |
| Database | **Amazon RDS for PostgreSQL** | Database relazionale gestito; subnet private, Multi-AZ in prod |
| Autenticazione | **Amazon Cognito** | User Pool; emette JWT (ID token) verificati dal backend |
| Registro immagini | **Amazon ECR** | Repository Docker privato |
| Build immagini | **AWS CodeBuild** | Costruzione server-side dell'immagine (nessun Docker locale) |
| Gestione segreti | **AWS Secrets Manager** | Custodisce la connection string del database |
| Rete | **VPC** (subnet pubbliche/private, NAT Gateway in prod) | Isolamento di rete; egress controllato |
| Osservabilità | **Amazon CloudWatch** | Log applicativi, metriche, alerting |
| Identità di servizio | **IAM Role** (task/execution) | Permessi minimi per task ed esecuzione |

---

## 4. Ciclo di vita di una richiesta

1. Il client invia una richiesta HTTPS con header `Authorization: Bearer <JWT>` all'**ALB**.
2. L'ALB instrada verso un task ECS Fargate sano (in base al target group + health check).
3. Il backend **verifica l'ID token Cognito** contro il JWKS del User Pool — validazione di firma,
   scadenza, emittente (`iss`), destinatario (`aud`) e `token_use = "id"`. Le chiavi pubbliche
   sono in cache; nessuna chiamata di rete per token già validati.
4. Il backend accede a RDS tramite connessione privata; la connection string proviene da Secrets
   Manager, iniettata nel container come segreto (mai in chiaro).
5. La risposta JSON torna al client. Ogni evento applicativo è tracciato su CloudWatch.

---

## 5. Autenticazione e autorizzazione

- **Identity provider**: Amazon Cognito User Pool. Gestione utenti, MFA, reset password delegati a
  Cognito.
- **Verifica token**: stateless, pura verifica JWKS lato backend (nessun SDK AWS richiesto per la
  validazione). Nessuna sessione server-side.
- **Autorizzazione**: ogni risorsa è filtrata per proprietario (`uid = sub` del token). Isolamento
  per utente.
- **Claims normalizzati**: `{uid, email, name, email_verified}` — l'applicazione non è accoppiata
  a Cognito.

---

## 6. Rete e sicurezza

| Livello | Misura |
|---|---|
| Trasporto | HTTPS sull'ALB tramite certificato **ACM** (produzione); redirect/terminazione TLS sul bilanciatore |
| Segmentazione | VPC con subnet **pubbliche** (ALB) e **private** (RDS; task in prod) |
| Egress (prod) | Task in subnet private con **NAT Gateway** per l'uscita controllata |
| Database | Security Group dedicato: accesso a RDS solo dai task, porta 5432 |
| Segreti | Secrets Manager; password RDS generata dalla piattaforma, mai nel codice né nello stato Terraform |
| Identità | IAM Role task/execution con permessi minimi (accesso al solo segreto necessario, pull ECR) |
| Immagini | ECR privato; build isolate su CodeBuild |

---

## 7. Alta disponibilità e continuità operativa

| Aspetto | Development | Production |
|---|---|---|
| Compute | 1 task Fargate | ≥ 2 task Fargate su AZ multiple, dietro ALB |
| Multi-AZ | Subnet in ≥ 2 AZ | ALB + task + RDS distribuiti su ≥ 2 AZ |
| Database HA | No | **RDS Multi-AZ** con failover automatico su standby |
| Backup DB | Retention 1 giorno | **Retention 7 giorni** + snapshot automatici |
| Deletion protection | No | Sì |
| Container Insights | No | Sì |

**RPO/RTO** (produzione): i backup automatici e i point-in-time recovery di RDS consentono
ripristino granulare; il failover Multi-AZ è automatico (RTO tipicamente 1–2 minuti).

---

## 8. Scalabilità

- **Compute**: scaling orizzontale aumentando il `desired_count` dei task (integrabile con ECS
  Service Auto Scaling su metriche CPU/richieste). L'ALB distribuisce il carico.
- **Database**: scaling verticale della classe RDS; read replica per carichi di lettura; storage
  auto-scaling.
- **Modello a domini**: *modular monolith*, evolvibile verso servizi separati.

---

## 9. Osservabilità

- **Log**: strutturati su CloudWatch Logs (log group `/ecs/<app>-<env>`), eventi applicativi
  tipizzati. Nessun dato sensibile loggato.
- **Metriche**: CPU/memoria task, richieste/latency ALB, connessioni RDS; Container Insights in
  prod.
- **Health check**: `/health` (liveness, usato dal target group ALB) e `/health/db`.

---

## 10. CI/CD

Deploy automatizzato su merge nel branch di produzione: quality gate → build immagine su
**CodeBuild** (server-side, tag = commit SHA) → push su ECR → aggiornamento del service ECS
(rolling deployment senza downtime). La migrazione database gira come task one-off. Rollback per
SHA o a una revisione precedente della task definition.

---

## 11. Driver di costo

| Voce | Modello |
|---|---|
| ECS Fargate | Pay-per-use (vCPU + memoria per durata dei task) |
| RDS | Costo per classe istanza + storage; Multi-AZ raddoppia il compute DB in prod |
| ALB | Costo orario + LCU (unità di capacità) |
| NAT Gateway (prod) | Costo orario + traffico processato |
| ECR / CodeBuild | Storage immagini + minuti di build |
| Secrets Manager / CloudWatch | Costi marginali proporzionali all'uso |

Voci fisse principali in prod: RDS Multi-AZ, ALB, NAT Gateway. In dev l'assenza di NAT e il
single-AZ contengono i costi.

---

## 12. Modello di responsabilità

AWS gestisce infrastruttura fisica, hypervisor, patching dei servizi gestiti (Fargate, RDS,
Cognito). Sono a carico del team applicativo: codice, policy IAM, configurazione VPC/Security
Group applicativa, schema dati, utenti Cognito. Sicurezza **condivisa** (shared responsibility).

---

## Riferimenti

- [SETUP_DEV.md](SETUP_DEV.md) · [SETUP_PROD.md](SETUP_PROD.md) — procedure di provisioning
- [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) — runbook operativo
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura applicativa (comune a tutti i provider)
