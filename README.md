# Portfolio — Vishal Kumar Singh

A full-stack personal portfolio built like a production system: a **Next.js** frontend, a layered **Spring Boot** API backed by **MySQL**, everything containerised with **Docker**, and a step-by-step path to **CI/CD, AWS and Kubernetes**.

![Java](https://img.shields.io/badge/Java-21-orange?logo=openjdk)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-4.2-6DB33F?logo=springboot&logoColor=white)
![MySQL](https://img.shields.io/badge/MySQL-8.4-4479A1?logo=mysql&logoColor=white)
![Flyway](https://img.shields.io/badge/Flyway-migrations-CC0200?logo=flyway&logoColor=white)
![Next.js](https://img.shields.io/badge/Next.js-16-000000?logo=nextdotjs)
![TypeScript](https://img.shields.io/badge/TypeScript-5-3178C6?logo=typescript&logoColor=white)
![Tailwind CSS](https://img.shields.io/badge/Tailwind%20CSS-4-06B6D4?logo=tailwindcss&logoColor=white)
![Redis](https://img.shields.io/badge/Redis-8-DC382D?logo=redis&logoColor=white)
![Kafka](https://img.shields.io/badge/Kafka-4-231F20?logo=apachekafka&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-compose-2496ED?logo=docker&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-ECS%20%C2%B7%20RDS%20%C2%B7%20CloudFront-FF9900?logo=amazonwebservices&logoColor=white)

**Live:** https://dxssrknfb9kyt.cloudfront.net

![Portfolio home page: dark theme hero with name, typing role and standing portrait](docs/screenshot.png)

---

## Architecture

### Locally (Docker Compose)

```mermaid
flowchart LR
    B["Browser"] -->|"page :3000"| FE["Next.js frontend<br/>(container)"]
    B -->|"POST /api/contact :8080"| BE["Spring Boot API<br/>(container)"]
    BE -->|"rate limit"| R[("Redis 8")]
    BE -->|"JDBC"| DB[("MySQL 8.4<br/>(container + volume)")]
    FL["Flyway migrations"] -.->|"on startup"| DB
    BE -->|"publish contact.received"| K[["Kafka 4 (KRaft)"]]
    K -->|"consume"| L["Notification listener"]
    L -->|"SMTP"| M["Mailpit<br/>inbox :8025"]
```

The notification email is **asynchronous**: the API saves the message, publishes a `contact.received` event and answers `202` right away. A Kafka listener sends the email in the background, retrying 3 times and parking failures on `contact.received.DLT`. If Kafka is down the request still succeeds (the producer buffers and retries; the message is in MySQL either way).

### On AWS (ap-southeast-2)

```mermaid
flowchart LR
    B["Browser"] -->|"HTTPS"| CF["CloudFront"]
    CF -->|"HTTP, CloudFront-only"| ALB["Application<br/>Load Balancer"]
    ALB -->|"/*"| WEB["ECS Fargate<br/>portfolio-web"]
    ALB -->|"/api/*"| API["ECS Fargate<br/>portfolio-api + Redis sidecar"]
    API --> RDS[("RDS MySQL<br/>private subnet")]
    GH["GitHub Actions"] -->|"OIDC → ECR → ECS deploy"| API
    GH --> WEB
```

The site is server-rendered by Next.js. The contact form posts to the Spring Boot API, which rate-limits by client IP in Redis, validates the message and stores it in MySQL. The schema is versioned with Flyway and applied automatically when the API starts. On AWS everything sits behind one CloudFront URL, so the form posts to a relative `/api/contact` and no CORS hop is needed.

---

## Features

**Frontend**
- Dark / light theme switch (no flash on load; preference saved per visitor)
- Hero with a transparent standing portrait, typing roles and a quick-facts strip (live local time, tech-stack marquee)
- "Numbers I'm proud of": animated instrument dials whose needles sweep in on scroll
- Experience tabs with a stat card per company (logo + headline number, e.g. 5.8× faster reports)
- Project case studies and a "learning in public" DevOps roadmap
- Contact form with per-field validation errors from the API
- Responsive down to phone width; respects reduced-motion settings

**Backend**
- `POST /api/contact` with Bean Validation and RFC 9457 problem-details errors
- Honeypot spam filter (bots are dropped silently)
- Redis fixed-window rate limit: 2 submissions / minute / IP → `429` + `Retry-After`; fails open if Redis is down
- Kafka event `contact.received` (JSON, keyed by message id) → listener emails the site owner, with Reply-To set to the visitor; retries + dead-letter topic; switchable with `app.kafka.enabled`
- Real client IP from `X-Forwarded-For`, trusting only a configured number of proxies (CloudFront + ALB on AWS)
- CORS restricted to the frontend origin (configurable via env)
- Actuator health with liveness / readiness probes (used by Docker and ECS)
- No personal data in logs

---

## Tech stack

| Layer | Technology |
|---|---|
| Frontend | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4 |
| Backend | Java 21, Spring Boot 4.2 (Web MVC, Validation, Data JPA, Actuator) |
| Database | MySQL 8.4, Flyway migrations, Hibernate (`ddl-auto=validate`) |
| Cache / rate limit | Redis 8 (Spring Data Redis) |
| Messaging | Apache Kafka 4 (KRaft, Spring for Apache Kafka), Spring Mail; Mailpit locally |
| Testing | JUnit 5, Mockito, MockMvc, Testcontainers (real MySQL, Redis, Kafka, Mailpit) |
| Containers | Multi-stage Dockerfiles, Docker Compose |
| CI/CD | GitHub Actions (path-filtered backend/frontend workflows), OIDC to AWS |
| Cloud | AWS ECR, ECS Fargate, ALB, RDS MySQL, Secrets Manager, CloudFront |

---

## Backend design

Feature-first packages, with clear layer boundaries inside each feature:

```
dev.vishal.portfolio
├── contact/
│   ├── event/        ContactReceivedEvent, ContactEventPublisher (Kafka / no-op)
│   ├── controller/   ContactController        HTTP only: route, status, @Valid, delegate
│   ├── dto/          ContactRequest/Response  API input/output shapes
│   ├── service/      ContactService           interface (business contract)
│   │   └── impl/     ContactServiceImpl       business rules
│   ├── repository/   ContactRepository        DAO interface
│   │   ├── impl/     JpaContactRepository     MySQL implementation
│   │   └── jpa/      Spring Data repository
│   ├── entity/       ContactMessageEntity     JPA mapping
│   ├── model/        ContactMessage           domain model (no framework annotations)
│   └── mapper/       ContactMapper            DTO ⇄ model
├── notification/     ContactNotificationListener  @KafkaListener → email
└── common/
    ├── config/       CORS, Clock, interceptor wiring, Kafka topics + retry/DLT
    ├── exception/    GlobalExceptionHandler   one place for all error responses
    └── ratelimit/    RateLimiter + RedisRateLimiter, ClientIpResolver, interceptor
```

Controllers and services depend on **interfaces**, so storage was swapped from in-memory to MySQL without touching either of them.

---

## Getting started

**Prerequisites:** Docker Desktop. (For running outside Docker: Java 21+ and Node.js 20+.)

### Run everything with Docker
```bash
docker compose up -d --build
```
| Service | URL |
|---|---|
| Website | http://localhost:3000 |
| API | http://localhost:8080 |
| Health | http://localhost:8080/actuator/health |
| MySQL | `localhost:3307` · db `portfolio` · user/password `portfolio` *(local only)* |
| Redis | `localhost:6380` |
| Kafka | `localhost:9094` (containers use `kafka:9092`) |
| Mail inbox (Mailpit) | http://localhost:8025 |

> Ports 3307/6380 (not 3306/6379) avoid clashing with a MySQL/Redis installed directly on Windows.

Stop with `docker compose down` (data is kept in a volume; `down -v` wipes it).

### Run for development
```bash
# 1. Database + Redis only
docker compose up -d mysql redis kafka mailpit

# 2. Backend (from backend/)
./mvnw spring-boot:run

# 3. Frontend (from frontend/)
npm install
npm run dev
```

### Tests
```bash
cd backend && ./mvnw test      # needs Docker running (Testcontainers starts MySQL, Redis, Kafka, Mailpit)
cd frontend && npm run lint
```

---

## API

Base URL: `http://localhost:8080`

### `POST /api/contact`
```json
{ "name": "Asha", "email": "asha@example.com", "message": "Hi Vishal, let's talk about a role." }
```
| Field | Rules |
|---|---|
| `name` | required, ≤ 80 chars |
| `email` | required, valid email, ≤ 120 chars |
| `message` | required, 10–2000 chars |

| Status | Body |
|---|---|
| `202 Accepted` | `{ "id": "…uuid…", "status": "received" }` |
| `400 Bad Request` | `{ "title": "Invalid request", "errors": { "email": "That doesn't look like a valid email" } }` |
| `429 Too Many Requests` | More than 2 submissions per minute from one IP; `Retry-After` header says when to retry |

### Health
`GET /actuator/health` · `/actuator/health/liveness` · `/actuator/health/readiness` → `{ "status": "UP" }`

---

## Configuration

The backend reads these environment variables (local defaults in parentheses):

| Variable | Purpose |
|---|---|
| `DB_URL` | JDBC URL (`jdbc:mysql://localhost:3307/portfolio`) |
| `DB_USERNAME` / `DB_PASSWORD` | Database credentials (`portfolio` / `portfolio`) |
| `APP_CORS_ALLOWED_ORIGINS` | Allowed frontend origins (`http://localhost:3000`) |
| `REDIS_HOST` / `REDIS_PORT` | Redis for rate limiting (`localhost` / `6380`) |
| `APP_KAFKA_ENABLED` | Kafka events + email on/off (`true` locally, `false` in `prod` for now) |
| `KAFKA_BOOTSTRAP_SERVERS` | Kafka address (`localhost:9094`) |
| `MAIL_HOST` / `MAIL_PORT` | SMTP server (`localhost` / `1025` = Mailpit) |
| `NOTIFICATION_TO` / `NOTIFICATION_FROM` | Notification email addresses |
| `APP_TRUSTED_PROXIES` | Proxies to skip in `X-Forwarded-For` (local `0`, AWS `2`) |

The frontend reads `NEXT_PUBLIC_API_URL` **at build time** (`http://localhost:8080` locally; empty on AWS so the form uses the relative `/api/contact`).

Production uses the `prod` Spring profile (`application-prod.properties`), which takes every value from environment variables; the database password comes from AWS Secrets Manager.

---

## Roadmap

- [x] Next.js frontend
- [x] Spring Boot API with layered architecture
- [x] MySQL + Flyway
- [x] Dockerfiles + Docker Compose
- [x] CI/CD with GitHub Actions: tests, image builds, automatic deploys to AWS (OIDC, no stored keys)
- [x] AWS deployment: ECR, ECS Fargate, Application Load Balancer, RDS MySQL, Secrets Manager
- [x] Redis rate limiting on the contact form (2 per minute per IP, 429 + Retry-After)
- [x] HTTPS via CloudFront (load balancer reachable only from CloudFront)
- [x] Kafka: async email notifications (local; AWS pending the EC2 move)
- [ ] Kubernetes manifests

---

## Author

**Vishal Kumar Singh**: Backend Engineer (Java, Spring Boot)
[LinkedIn](https://www.linkedin.com/in/vishal-kumar-singh-686523186/) · [GitHub](https://github.com/Vishu2001)
