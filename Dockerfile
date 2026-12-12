FROM ruby:3.4-slim

# Some gems contain C code and need a compiler during installation.
RUN apt-get update && apt-get install -y --no-install-recommends build-essential && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Copy the Gemfile first, so Docker re-installs gems only when it changes.
COPY Gemfile Gemfile.lock ./
RUN bundle install

COPY . .

CMD ["ruby", "bot.rb"]
