-- Foto dos treinadores dos clubes (caminho no armazenamento «fotos», na pasta do clube).
alter table treinadores add column if not exists foto_path text;
