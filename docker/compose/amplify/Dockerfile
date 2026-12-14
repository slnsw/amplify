# Use the official Ruby image with version 3.4.13 as the base image
FROM ruby:3.4.13-slim-trixie

# Set the working directory in the container
WORKDIR /app

RUN apt-get clean && rm -rf /var/lib/apt/lists/*

# Install essential dependencies
RUN apt-get update \
    && apt-get install -y \
        nodejs \
        npm \
        libpq-dev \
        postgresql-client \
    && rm -rf /var/lib/apt/lists/*

# Copy the Gemfile and Gemfile.lock into the image and install gems
COPY Gemfile Gemfile.lock ./
RUN bundle install

# Run npm install --ignore-scripts
RUN npm install --ignore-scripts

# Precompile all assets
RUN bundle exec assets:precompile

# Copy ssl pem keys
COPY /etc/letsencrypt/amplify.gov.au/fullchain.pem .
COPY /etc/letsencrypt/amplify.gov.au/privkey.pem .

# Copy the rest of the application code into the image
COPY . .

# Expose port 3000 to the host
EXPOSE 3000
