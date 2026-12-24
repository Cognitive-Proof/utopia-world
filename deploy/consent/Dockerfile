# The Consent Registry (Cognitive-Proof/utopia-consent) for Cloud Run. The build context is made by context.sh: the
# repos it builds against, each at a committed HEAD, side by side as in a local checkout.
FROM rust:1-bookworm AS build
WORKDIR /src
COPY . .
RUN cd utopia-consent && cargo build --release --locked --bin utopia-consent

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3 && rm -rf /var/lib/apt/lists/*
COPY consent-a-tron/contracts /app/contracts
COPY consent-a-tron/schemas /app/schemas
COPY consent-a-tron/contexts /app/contexts
COPY --from=build /src/utopia-consent/target/release/utopia-consent /usr/local/bin/utopia-consent
# For photos when GCS_BUCKET isn't set (deployed, they go to the bucket)
RUN mkdir -p /app/data && chown nobody /app/data
ENV APP_ROOT=/app PORT=8080
USER nobody
EXPOSE 8080
CMD ["utopia-consent"]
