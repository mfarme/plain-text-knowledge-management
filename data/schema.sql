-- PKM System PostgreSQL Schema
-- Core tables. Add your own data structures as needed. Delete ones you don't need.

-- Enum types for status fields
CREATE TYPE project_status AS ENUM ('active', 'completed', 'blocked', 'archived');
CREATE TYPE task_status AS ENUM ('todo', 'in_progress', 'done', 'abandoned');
CREATE TYPE publication_status AS ENUM ('planning', 'writing', 'submitted', 'published');
CREATE TYPE job_application_status AS ENUM ('applied', 'interviewed', 'offered', 'rejected', 'accepted', 'ghosted');

-- Projects tracking
CREATE TABLE projects (
    project_id SERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    status project_status DEFAULT 'active', -- active, completed, blocked, archived
    start_date DATE,
    end_date DATE,
    description TEXT,
    repository_url VARCHAR(500),
    notes_path VARCHAR(500), -- Path to related markdown files
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

--Tasks tracking (relational to projects)
CREATE TABLE tasks (
    task_id SERIAL PRIMARY KEY,
    project_id INT REFERENCES projects(project_id) ON DELETE CASCADE,
    title VARCHAR(255) NOT NULL,
    description TEXT,
    status task_status DEFAULT 'todo', -- todo, in_progress, done, abandoned
    priority VARCHAR(50) DEFAULT 'medium', -- low, medium, high
    due_date DATE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Publications and research papers
-- BibTeX entry types for publications
CREATE TYPE bibtex_entry_type AS ENUM (
    'article',
    'book',
    'inbook',
    'incollection',
    'inproceedings',
    'conference',
    'proceedings',
    'booklet',
    'manual',
    'mastersthesis',
    'phdthesis',
    'techreport',
    'unpublished',
    'misc'
);

CREATE TABLE publications (
    id SERIAL PRIMARY KEY,
    citekey VARCHAR(128) NOT NULL UNIQUE, -- BibTeX citation key, e.g., Doe2024GreatPaper
    entry_type bibtex_entry_type NOT NULL DEFAULT 'article', -- BibTeX entry type
    title VARCHAR(500) NOT NULL,
    authors TEXT[],
    editors TEXT[],
    publication_date DATE,
    year SMALLINT GENERATED ALWAYS AS (EXTRACT(YEAR FROM publication_date)::SMALLINT) STORED,
    month SMALLINT GENERATED ALWAYS AS (EXTRACT(MONTH FROM publication_date)::SMALLINT) STORED,
    journal VARCHAR(255),
    booktitle VARCHAR(255),
    volume VARCHAR(50),
    number VARCHAR(50),
    pages VARCHAR(50),
    publisher VARCHAR(255),
    address VARCHAR(255),
    edition VARCHAR(50),
    series VARCHAR(255),
    isbn VARCHAR(32),
    issn VARCHAR(32),
    doi VARCHAR(255),
    url VARCHAR(500),
    status publication_status DEFAULT 'published', -- planning, writing, submitted, published
    notes_path VARCHAR(500), -- Link to markdown notes
    tags TEXT[],
    abstract TEXT,
    bibtex_custom JSONB, -- for non-standard BibTeX fields
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT publications_year_chk CHECK (year IS NULL OR year BETWEEN 1000 AND 2100),
    CONSTRAINT publications_month_chk CHECK (month IS NULL OR month BETWEEN 1 AND 12)
);

-- Helpful indexes
CREATE UNIQUE INDEX idx_publications_doi_unique ON publications(doi) WHERE doi IS NOT NULL;
CREATE INDEX idx_publications_entry_type ON publications(entry_type);
CREATE INDEX idx_publications_authors_gin ON publications USING GIN (authors);
CREATE INDEX idx_publications_editors_gin ON publications USING GIN (editors);
CREATE INDEX idx_publications_tags_gin ON publications USING GIN (tags);

-- View to export publications as BibTeX strings
CREATE OR REPLACE VIEW publications_bibtex AS
SELECT
    p.id,
    p.citekey,
    (
        '@' || p.entry_type::text || '{' || p.citekey || ',' ||
        E'\n  title = {' || p.title || '},' ||
        CASE WHEN p.authors IS NOT NULL AND array_length(p.authors, 1) > 0 THEN E'\n  author = {' || array_to_string(p.authors, ' and ') || '},' ELSE '' END ||
        CASE WHEN p.editors IS NOT NULL AND array_length(p.editors, 1) > 0 THEN E'\n  editor = {' || array_to_string(p.editors, ' and ') || '},' ELSE '' END ||
        CASE WHEN p.journal IS NOT NULL THEN E'\n  journal = {' || p.journal || '},' ELSE '' END ||
        CASE WHEN p.booktitle IS NOT NULL THEN E'\n  booktitle = {' || p.booktitle || '},' ELSE '' END ||
        CASE WHEN p.year IS NOT NULL THEN E'\n  year = {' || p.year::text || '},' ELSE '' END ||
        CASE WHEN p.month IS NOT NULL THEN E'\n  month = {' || p.month::text || '},' ELSE '' END ||
        CASE WHEN p.volume IS NOT NULL THEN E'\n  volume = {' || p.volume || '},' ELSE '' END ||
        CASE WHEN p.number IS NOT NULL THEN E'\n  number = {' || p.number || '},' ELSE '' END ||
        CASE WHEN p.pages IS NOT NULL THEN E'\n  pages = {' || p.pages || '},' ELSE '' END ||
        CASE WHEN p.publisher IS NOT NULL THEN E'\n  publisher = {' || p.publisher || '},' ELSE '' END ||
        CASE WHEN p.address IS NOT NULL THEN E'\n  address = {' || p.address || '},' ELSE '' END ||
        CASE WHEN p.edition IS NOT NULL THEN E'\n  edition = {' || p.edition || '},' ELSE '' END ||
        CASE WHEN p.series IS NOT NULL THEN E'\n  series = {' || p.series || '},' ELSE '' END ||
        CASE WHEN p.isbn IS NOT NULL THEN E'\n  isbn = {' || p.isbn || '},' ELSE '' END ||
        CASE WHEN p.issn IS NOT NULL THEN E'\n  issn = {' || p.issn || '},' ELSE '' END ||
        CASE WHEN p.doi IS NOT NULL THEN E'\n  doi = {' || p.doi || '},' ELSE '' END ||
        CASE WHEN p.url IS NOT NULL THEN E'\n  url = {' || p.url || '},' ELSE '' END ||
        CASE WHEN p.abstract IS NOT NULL THEN E'\n  annote = {' || p.abstract || '},' ELSE '' END ||
        CASE WHEN p.note IS NOT NULL THEN E'\n  note = {' || p.note || '},' ELSE '' END ||
        E'\n}'
    ) AS bibtex
FROM publications p;

-- Helper function to export all publications as a single BibTeX string
CREATE OR REPLACE FUNCTION export_publications_bibtex()
RETURNS text
LANGUAGE SQL
AS $$
    SELECT COALESCE(string_agg(bibtex, E'\n'), '')
    FROM publications_bibtex
    ORDER BY citekey;
$$;

-- Notes metadata (files remain in git; DB indexes metadata for search/joins)
CREATE TABLE notes (
    note_id SERIAL PRIMARY KEY,
    path VARCHAR(500) NOT NULL UNIQUE, -- repo-relative path to .md/.qmd
    title VARCHAR(255),
    tags TEXT[],
    frontmatter JSONB, -- parsed YAML/TOML frontmatter (optional)
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    tsv tsvector GENERATED ALWAYS AS (
        to_tsvector('english',
            coalesce(title, '') || ' ' ||
            coalesce(array_to_string(tags, ' '), '')
        )
    ) STORED
);

-- Backlink graph between notes
CREATE TABLE note_links (
    src_note_id INT NOT NULL REFERENCES notes(note_id) ON DELETE CASCADE,
    dst_note_id INT NOT NULL REFERENCES notes(note_id) ON DELETE CASCADE,
    link_text VARCHAR(255),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (src_note_id, dst_note_id)
);

-- Optional: link notes to publications/projects
CREATE TABLE publication_notes (
    publication_id INT NOT NULL REFERENCES publications(id) ON DELETE CASCADE,
    note_id INT NOT NULL REFERENCES notes(note_id) ON DELETE CASCADE,
    PRIMARY KEY (publication_id, note_id)
);

CREATE TABLE project_notes (
    project_id INT NOT NULL REFERENCES projects(project_id) ON DELETE CASCADE,
    note_id INT NOT NULL REFERENCES notes(note_id) ON DELETE CASCADE,
    PRIMARY KEY (project_id, note_id)
);

-- Job search tracking
CREATE TABLE job_search (
    id SERIAL PRIMARY KEY,
    company VARCHAR(255) NOT NULL,
    position VARCHAR(255) NOT NULL,
    status job_application_status DEFAULT 'applied', -- applied, interviewed, offered, rejected, accepted
    application_date DATE,
    salary_min INT,
    salary_max INT,
    location VARCHAR(255),
    remote_option BOOLEAN DEFAULT FALSE,
    contact_person VARCHAR(255),
    contact_email VARCHAR(255),
    notes_path VARCHAR(500), -- Link to related notes
    next_action VARCHAR(500),
    next_action_date DATE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Simple contacts/people database
CREATE TABLE contacts (
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255),
    company VARCHAR(255),
    role VARCHAR(255),
    linkedin_url VARCHAR(500),
    notes TEXT,
    last_contact_date DATE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Create indexes for better performance
CREATE INDEX idx_projects_status ON projects(status);
CREATE INDEX idx_projects_created_at ON projects(created_at);
CREATE INDEX idx_publications_status ON publications(status);
CREATE INDEX idx_publications_citekey ON publications(citekey);
CREATE INDEX idx_job_search_status ON job_search(status);
CREATE INDEX idx_job_search_company ON job_search(company);
CREATE INDEX idx_notes_tags_gin ON notes USING GIN (tags);
CREATE INDEX idx_notes_tsv_gin ON notes USING GIN (tsv);
CREATE INDEX idx_contacts_name ON contacts(name);