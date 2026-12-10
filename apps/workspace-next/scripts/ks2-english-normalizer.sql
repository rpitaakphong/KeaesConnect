create or replace function public.normalize_math_answer(value text, mode text default 'text')
returns text
language sql
immutable
as $$
  select case
    when mode = 'englishExact' then btrim(regexp_replace(translate(translate(coalesce(value, ''), '‘’“”', concat(chr(39),chr(39),chr(34),chr(34))), chr(9)||chr(10)||chr(11)||chr(12)||chr(13)||chr(133)||chr(160)||chr(5760)||chr(8192)||chr(8193)||chr(8194)||chr(8195)||chr(8196)||chr(8197)||chr(8198)||chr(8199)||chr(8200)||chr(8201)||chr(8202)||chr(8232)||chr(8233)||chr(8239)||chr(8287)||chr(12288)||chr(65279), repeat(' ',25)), ' +', ' ', 'g'))
    when mode = 'englishText' then lower(btrim(regexp_replace(translate(translate(coalesce(value, ''), '‘’“”', concat(chr(39),chr(39),chr(34),chr(34))), chr(9)||chr(10)||chr(11)||chr(12)||chr(13)||chr(133)||chr(160)||chr(5760)||chr(8192)||chr(8193)||chr(8194)||chr(8195)||chr(8196)||chr(8197)||chr(8198)||chr(8199)||chr(8200)||chr(8201)||chr(8202)||chr(8232)||chr(8233)||chr(8239)||chr(8287)||chr(12288)||chr(65279), repeat(' ',25)), ' +', ' ', 'g')))
    when mode = 'time' then btrim(regexp_replace(regexp_replace(lower(coalesce(value, '')), '[\.\s]+', ':', 'g'), '[^0-9:]+', '', 'g'), ':')
    else btrim(regexp_replace(lower(coalesce(value, '')), '[^a-z0-9+]+', ' ', 'g'))
  end;
$$;
