# PixelPusher (Cognitive-Proof/utopia-pixelpusher) for Cloud Run. The build context is made by
# context.sh: each repo it builds against, at a committed HEAD, side by side as in a local checkout.
FROM node:25-bookworm-slim AS web
WORKDIR /src/utopia-pixelpusher/web
COPY utopia-pixelpusher/web/package.json utopia-pixelpusher/web/package-lock.json ./
RUN npm ci
COPY utopia-pixelpusher/web ./
RUN npm run build

FROM rust:1-bookworm AS server
WORKDIR /src
COPY did-com-o-tron did-com-o-tron
COPY consent-a-tron consent-a-tron
COPY utopia-pixelpusher utopia-pixelpusher
RUN cd utopia-pixelpusher && cargo build --release --locked --bin pixelpusher-server

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=server /src/utopia-pixelpusher/target/release/pixelpusher-server /app/pixelpusher-server
COPY --from=web /src/utopia-pixelpusher/web/dist /app/web
ENV HOST=0.0.0.0 PORT=8080 WEB_DIST=/app/web PKI_DIR=/nonexistent
USER nobody
EXPOSE 8080
CMD ["/app/pixelpusher-server"]
