# PTKM

## Plain Text Knowledge Management

Keep your knowledge private, local, and fast.

## Why?

Notion is great but is bound to the GUI. They are making the design choices for you. :(

Obsidian is great but has limited database functionality, usage of CLI, and code execution. :(

Why leave your IDE to take notes, when you can stay in your favorite IDE (you're already there anyway) and just use plain text files and a postgres database?

-   Simple file-based storage: Your notes are just files in a directory, making them easy to manage and version control.
-   Powerful querying: Use SQL to query your notes metadata, enabling advanced search and organization.
-   Extensible: Add custom scripts and tools to process your notes in any way you like.
-   Fast and lightweight: Minimal dependencies and a small footprint make it easy to run anywhere thanks to Docker.
-   Need a mobile solution? After cloning the repository, take notes on the go by adding issues to your GitHub repository.

## Benefits

1.  You can use version control
2.  You can create branches
3.  You can add collaborators
4.  You can build a robust database back-end and use the SQL skills you already have
5.  You can build your own features
6.  You can keep your data and stay in your IDE.

## Usage

## Prerequisites

1.  Docker (loads the Postgres database and Python environment)

### Clone the repo and compose with Docker

``` bash
git clone https://github.com/mfarme/plain-text-knowledge-management.git
cd plain-text-knowledge-management
cd data
docker-compose up - postgres 
docker-compose up - indexer
```

# Features

## Notes indexer

This repo keeps Markdown/Quarto/txt notes in `notebook/` and indexes metadata into Postgres.

Optional: watch for changes continuously

``` bash
cd data
docker-compose up indexer-watch

# Ctrl+C in terminal to shutdown
# docker-compose stop indexer-watch if detached
```