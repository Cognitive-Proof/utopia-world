# Type-O (Cognitive-Proof/utopia-type-o) for Cloud Run. The build context is made by deploy.sh: each
# repo Type-O builds against, at a committed HEAD, side by side as in a local checkout.
FROM node:25-bookworm-slim AS web
WORKDIR /src/utopia-type-O/web
COPY utopia-type-O/web/package.json utopia-type-O/web/package-lock.json ./
RUN npm ci
COPY utopia-type-O/web ./
RUN npm run build

FROM rust:1-bookworm AS server
WORKDIR /src
COPY c2pa-signing-service-rust c2pa-signing-service-rust
COPY did-com-o-tron did-com-o-tron
COPY consent-a-tron consent-a-tron
COPY utopia-type-O utopia-type-O
RUN cd utopia-type-O && cargo build --release --locked

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=server /src/utopia-type-O/target/release/type-o /app/type-o
COPY --from=web /src/utopia-type-O/web/dist /app/web
ENV HOST=0.0.0.0 PORT=8080 WEB_DIST=/app/web
USER nobody
EXPOSE 8080
CMD ["/app/type-o"]
