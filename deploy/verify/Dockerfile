# verify.utopia-world.dev: the Utopia Verifier's page in front of the credential checks (front.mjs). The build context is made
# by context.sh: the repositories side by side, each at its committed HEAD.
FROM node:22-bookworm-slim AS page
WORKDIR /src
COPY c2pa-react-component c2pa-react-component
COPY c2pa-react-cawg-component c2pa-react-cawg-component
COPY utopia-delegate/package.json utopia-delegate/package-lock.json utopia-delegate/
RUN for d in c2pa-react-component c2pa-react-cawg-component; do (cd $d && npm ci --ignore-scripts && npm run build) || exit 1; done; \
    cd utopia-delegate && npm ci --ignore-scripts
COPY utopia-delegate utopia-delegate
COPY utopia-verifier utopia-verifier
RUN cd utopia-verifier && npm ci && npm run build

FROM node:22-bookworm-slim AS checks
WORKDIR /app
COPY credential-verifying-service/package.json credential-verifying-service/package-lock.json ./
RUN npm ci
COPY credential-verifying-service/tsconfig.json ./
COPY credential-verifying-service/src ./src
RUN npm run build && npm prune --omit=dev

FROM node:22-bookworm-slim
WORKDIR /app
ENV NODE_ENV=production PORT=8080
COPY --from=checks /app/package.json ./
COPY --from=checks /app/node_modules ./node_modules
COPY --from=checks /app/dist ./dist
COPY credential-verifying-service/config ./config
COPY credential-verifying-service/schemas ./schemas
COPY --from=page /src/utopia-verifier/dist ./page
COPY front.mjs ./
USER node
EXPOSE 8080
CMD ["node", "front.mjs"]
