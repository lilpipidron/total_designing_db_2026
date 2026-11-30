create index if not exists review_entity_idx on
    review (entity_type,
    entity_id);

create or replace
function rating_change() returns trigger
language plpgsql as $$
declare
v_type review_entity_type;

v_id uuid;

v_rating numeric;

begin
for v_type,
v_id in
select
    coalesce(new.entity_type, old.entity_type),
    coalesce(new.entity_id, old.entity_id)
union all
select
    old.entity_type,
    old.entity_id
    where
	tg_op = 'UPDATE'
	and (old.entity_type,
	old.entity_id) is distinct
from
    (new.entity_type,
    new.entity_id)
    loop
    if v_type = 'заказ' then
    continue;
end if;

select
    round(avg(r.rating), 2)
into
    v_rating
from
    review r
where
    r.entity_type = v_type
  and r.entity_id = v_id;

if v_type = 'блюдо' then
update
    product
set
    rating = v_rating
where
    product_id = v_id
  and rating is distinct
from
    v_rating;

elsif v_type = 'ресторан' then
update
    restaurant
set
    rating = v_rating
where
    restaurant_id = v_id
  and rating is distinct
from
    v_rating;
end if;
end loop;

return null;
end $$;

create or replace
trigger review_rating_trg
    after
insert
	or
update
    or
delete
on
	review
    for each row execute function rating_change();
