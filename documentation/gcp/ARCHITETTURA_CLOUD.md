# Architettura Cloud — Google Cloud Platform

> Documento tecnico di architettura. Descrive l'infrastruttura cloud su cui è erogato il
> backend, i componenti gestiti, i flussi dati, il modello di sicurezza, la continuità operativa
> e i driver di costo. Destinato a stakeholder tecnici e al cliente finale.

---

## 1. Sintesi esecutiva

Il backend è erogato su **Google Cloud Platform** con un'architettura **serverless e gestita**:
il compute (Cloud Run) scala automaticamente in base al traffico, il database (Cloud SQL) è un
servizio gestito con backup e alta disponibilità, l'autenticazione è delegata a **Firebase
Authentication**. Non esistono server da amministrare: patching, scaling e disponibilità sono a
carico della piattaforma (modello *fully managed*).

L'ambiente è replicato su due progetti GCP separati — **development** e **production** — con
isolamento completo di billing, IAM e risorse.

---

## 2. Diagramma logico

```
                        ┌─────────────────────────────────────────────┐
   Client web/mobile    │                Google Cloud                  │
        │               │                                             │
        │  HTTPS         │   ┌──────────────┐      ┌────────────────┐  │
        ├───────────────────▶│  Cloud Run   │─────▶│   Cloud SQL    │  │
        │  Bearer JWT    │   │  (backend)   │ SQL  │  PostgreSQL    │  │
        │               │   └──────┬───────┘      │  (IP privato)  │  │
        │               │          │              └────────────────┘  │
        │  verifica      │          │ legge segreti                    │
        │  token         │          ▼                                  │
        │               │   ┌──────────────┐      ┌────────────────┐  │
        └───────────────────│   Firebase   │      │ Secret Manager │  │
     verifica JWKS       │   │     Auth     │      └────────────────┘  │
                         │   └──────────────┘                          │
                         │   Artifact Registry · Cloud Build · VPC     │
                         └─────────────────────────────────────────────┘
```

---

## 3. Inventario componenti

| Componente | Servizio GCP | Ruolo |
|---|---|---|
| Compute applicativo | **Cloud Run** | Esegue il container del backend FastAPI; scaling automatico (incl. scale-to-zero in dev) |
| Database | **Cloud SQL for PostgreSQL** | Database relazionale gestito; IP privato in produzione |
| Autenticazione | **Firebase Authentication** | Identity provider; emette e firma i JWT verificati dal backend |
| Registro immagini | **Artifact Registry** | Repository Docker privato delle immagini applicative |
| Build immagini | **Cloud Build** | Costruzione server-side dell'immagine container (nessun Docker locale) |
| Gestione segreti | **Secret Manager** | Custodisce credenziali DB e configurazione sensibile |
| Rete | **VPC + Direct VPC Egress** | Rete privata; il traffico verso il DB non transita da Internet (prod) |
| Osservabilità | **Cloud Logging / Monitoring** | Log strutturati, metriche, alerting |
| Identità di servizio | **IAM Service Account** | Identità del backend con permessi minimi (least privilege) |

---

## 4. Ciclo di vita di una richiesta

1. Il client invia una richiesta HTTPS con header `Authorization: Bearer <JWT>`.
2. Cloud Run instrada la richiesta a un'istanza del container (avviandone una se necessario).
3. Il backend **verifica il JWT** contro le chiavi pubbliche (JWKS) di Firebase — nessuna chiamata
   di rete per token già validati (chiavi in cache). Il token viene validato per firma, scadenza,
   emittente (`iss`) e destinatario (`aud`).
4. Il backend legge/scrive su Cloud SQL tramite connessione privata; le credenziali provengono da
   Secret Manager (in produzione: autenticazione IAM senza password).
5. La risposta JSON torna al client. Ogni evento applicativo è tracciato su Cloud Logging.

---

## 5. Autenticazione e autorizzazione

- **Identity provider**: Firebase Authentication (email/password, social login, ecc. secondo
  configurazione). La gestione utenti, reset password e MFA è delegata a Firebase.
- **Verifica token**: stateless lato backend. Il backend non mantiene sessioni: ogni richiesta è
  autenticata dal JWT. Le chiavi di firma sono ruotate automaticamente da Google.
- **Autorizzazione**: ogni risorsa è filtrata per proprietario (`uid` estratto dal token). Un
  utente accede solo ai propri dati.
- **Claims normalizzati**: il backend riduce il token a `{uid, email, name, email_verified}`,
  indipendente dal provider — l'applicazione non è accoppiata a Firebase.

---

## 6. Rete e sicurezza

| Livello | Misura |
|---|---|
| Trasporto | HTTPS obbligatorio (TLS gestito da Cloud Run) |
| Database (prod) | **IP privato**, accesso solo dalla VPC via Direct VPC Egress; SSL obbligatorio (`ENCRYPTED_ONLY`) |
| Database (dev) | IP pubblico accessibile solo via Cloud SQL Auth Proxy autenticato |
| Segreti | Secret Manager; i valori non sono mai nello stato Terraform né nel codice |
| Identità | Service Account dedicato con permessi minimi; in prod il DB usa **IAM Database Authentication** (nessuna password applicativa) |
| Immagini | Artifact Registry privato; build isolate su Cloud Build |
| Superficie applicativa | La sicurezza è a livello applicativo tramite verifica JWT nel middleware |

---

## 7. Alta disponibilità e continuità operativa

| Aspetto | Development | Production |
|---|---|---|
| Compute | Scale-to-zero (0 istanze a riposo) | Min 1 istanza (nessun cold start), autoscaling |
| Database HA | No | **Sì** — configurazione REGIONAL con failover automatico su zona secondaria |
| Backup DB | No | **Sì** — backup giornalieri, retention 7 giorni + Point-In-Time Recovery |
| Deletion protection | No | Sì |
| Multi-zona | Cloud Run multi-zona nativo | Cloud Run + Cloud SQL failover cross-zona |

**RPO/RTO** (produzione): PITR consente il ripristino a un istante preciso (RPO nell'ordine dei
minuti); il failover HA di Cloud SQL è automatico (RTO nell'ordine dei minuti).

---

## 8. Scalabilità

- **Compute**: Cloud Run scala orizzontalmente in automatico in base a richieste concorrenti
  (limite massimo configurabile). Nessun intervento manuale.
- **Database**: scaling verticale (tier macchina Cloud SQL) senza downtime pianificato; read
  replica aggiungibili per carichi di lettura elevati.
- **Modello a domini**: il backend è un *modular monolith* — evoluzione verso servizi separati
  possibile senza riscrittura.

---

## 9. Osservabilità

- **Log**: strutturati (JSON) su Cloud Logging, con eventi applicativi tipizzati
  (`{entità}.{azione}.{esito}`). Nessun dato sensibile o PII loggato.
- **Metriche**: latenza, error rate, utilizzo istanze e DB su Cloud Monitoring.
- **Health check**: endpoint `/health` (liveness) e `/health/db` (connessione DB).

---

## 10. CI/CD

Deploy automatizzato su merge nel branch di produzione: quality gate (lint, type-check, test) →
build immagine su Cloud Build (tag = commit SHA, deterministico) → migrazione database (Cloud Run
Job) → deploy Cloud Run. Rollback a un commit preciso possibile grazie al tagging per SHA.

---

## 11. Driver di costo

| Voce | Modello |
|---|---|
| Cloud Run | Pay-per-use (CPU/memoria per richiesta); costo ~0 a riposo in dev |
| Cloud SQL | Costo per tier macchina + storage; principale voce fissa (HA raddoppia in prod) |
| Artifact Registry / Cloud Build | Storage immagini + minuti di build |
| Secret Manager / Logging | Costi marginali proporzionali all'uso |
| Rete | Egress Internet a consumo |

Il modello serverless minimizza i costi fissi: in assenza di traffico l'ambiente dev tende a
costo trascurabile.

---

## 12. Modello di responsabilità

Google gestisce infrastruttura fisica, hypervisor, patching dei servizi gestiti, disponibilità di
piattaforma. Sono a carico del team applicativo: codice, configurazione IAM, schema dati,
gestione utenti applicativi. La sicurezza è **condivisa** (shared responsibility).

---

## Riferimenti

- [SETUP_DEV.md](SETUP_DEV.md) · [SETUP_PROD.md](SETUP_PROD.md) — procedure di provisioning
- [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md) — runbook operativo
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura applicativa (comune a tutti i provider)
