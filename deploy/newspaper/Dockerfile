# The Utopia Newspaper (Cognitive-Proof/utopia-newspaper) for Cloud Run. The build context is made by deploy.sh: each
# repo Type-O builds against, at a committed HEAD, side by side as in a local checkout.
FROM node:25-bookworm-slim AS web
WORKDIR /src/utopia-newspaper/web
COPY utopia-newspaper/web/package.json utopia-newspaper/web/package-lock.json ./
RUN npm ci
COPY utopia-newspaper/web ./
RUN npm run build

FROM rust:1-bookworm AS server
WORKDIR /src
COPY c2pa-signing-service-rust c2pa-signing-service-rust
COPY did-com-o-tron did-com-o-tron
COPY consent-a-tron consent-a-tron
COPY utopia-newspaper utopia-newspaper
RUN cd utopia-newspaper && cargo build --release --locked

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=server /src/utopia-newspaper/target/release/utopia-newspaper /app/utopia-newspaper
COPY --from=web /src/utopia-newspaper/web/dist /app/web
ENV HOST=0.0.0.0 PORT=8080 WEB_DIST=/app/web STORAGE_DIR=/data/posts
USER nobody
EXPOSE 8080
CMD ["/app/utopia-newspaper"]
