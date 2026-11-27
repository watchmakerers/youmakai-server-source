FROM node:24-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY gate.js .
USER node
CMD ["node", "gate.js"]
