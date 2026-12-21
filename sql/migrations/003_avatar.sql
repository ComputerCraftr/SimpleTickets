-- Existing avatar URLs are deliberately discarded and are never fetched.
\if :fresh_install
\else
alter table "user" drop column avatar_url;
\endif
create table avatar (id serial8 primary key unique, user_id int8 not null, preset varchar null, image bytea null, updated_at timestamp with time zone not null);
alter table avatar add constraint unique_avatar unique(user_id);
alter table avatar add constraint avatar_user_id_fkey foreign key(user_id) references "user"(id) on delete restrict on update restrict;
alter table avatar add constraint avatar_content_check check ((preset is not null and preset in ('sun','moon','leaf','wave') and image is null) or (preset is null and image is not null and octet_length(image) between 1 and 262144));
grant select, insert, update, delete on avatar to simpletickets_app;
grant usage on sequence avatar_id_seq to simpletickets_app;
insert into schema_migrations(version) values (3);
