-- Finds saved before store tags were cleaned out still carry reasons like "Shares your brand_new balance details".
-- Those lines go; every other reason stays.
update public.finds
   set why = array(select w from unnest(why) w where not (w ~ '^(Shares your|Like your taste photos)' and w ~ '[_:=|]'))
 where exists (select 1 from unnest(why) w where w ~ '^(Shares your|Like your taste photos)' and w ~ '[_:=|]');
