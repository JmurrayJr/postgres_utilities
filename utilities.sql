CREATE SCHEMA util;


CREATE FUNCTION util.datediff(units character varying, start_t timestamp without time zone, end_t timestamp without time zone) RETURNS integer
    LANGUAGE plpgsql
    AS $$
   DECLARE
     diff_interval INTERVAL; 
     diff INT = 0;
     years_diff INT = 0;
   BEGIN
     IF units IN ('yy', 'yyyy', 'year', 'mm', 'm', 'month') THEN
       years_diff = DATE_PART('year', end_t) - DATE_PART('year', start_t);
 
       IF units IN ('yy', 'yyyy', 'year') THEN
         -- SQL Server does not count full years passed (only difference between year parts)
         RETURN years_diff;
       ELSE
         -- If end month is less than start month it will subtracted
         RETURN years_diff * 12 + (DATE_PART('month', end_t) - DATE_PART('month', start_t)); 
       END IF;
     END IF;
 
     -- Minus operator returns interval 'DDD days HH:MI:SS'  
     diff_interval = end_t - start_t;
 
     diff = diff + DATE_PART('day', diff_interval);
 
     IF units IN ('wk', 'ww', 'week') THEN
       diff = diff/7;
       RETURN diff;
     END IF;
 
     IF units IN ('dd', 'd', 'day') THEN
       RETURN diff;
     END IF;
 
     diff = diff * 24 + DATE_PART('hour', diff_interval); 
 
     IF units IN ('hh', 'hour') THEN
        RETURN diff;
     END IF;
 
     diff = diff * 60 + DATE_PART('minute', diff_interval);
 
     IF units IN ('mi', 'n', 'minute') THEN
        RETURN diff;
     END IF;
 
     diff = diff * 60 + DATE_PART('second', diff_interval);
 
     RETURN diff;
   END;
   $$;


--
-- Name: disable_fks(); Type: PROCEDURE; Schema: util; Owner: -
--

CREATE PROCEDURE util.disable_fks()
    LANGUAGE plpgsql
    AS $$
DECLARE
    rec record;
BEGIN
    FOR rec IN 
        SELECT table_schema, table_name
        FROM information_schema.table_constraints tc 
        WHERE table_schema IN ('cfg','cust','dim','ext','fact','stg','util')
    LOOP
    	EXECUTE format('ALTER TABLE %I.%I DISABLE TRIGGER ALL;', rec.table_schema, rec.table_name);
    END LOOP;
END;	
$$;


--
-- Name: enable_fks(); Type: PROCEDURE; Schema: util; Owner: -
--

CREATE PROCEDURE util.enable_fks()
    LANGUAGE plpgsql
    AS $$
DECLARE
    rec record;
BEGIN
    FOR rec IN 
        SELECT table_schema, table_name
        FROM information_schema.table_constraints tc
        WHERE table_schema IN ('cfg','cust','dim','ext','fact','stg','util')
    LOOP
    	EXECUTE format('ALTER TABLE %I.%I ENABLE TRIGGER ALL;', rec.table_schema, rec.table_name);
    END LOOP;
END;	
$$;


--
-- Name: fuzzy_match_string(character varying, character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.fuzzy_match_string(pattern character varying, string character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
DECLARE new_pattern varchar := '%';
		is_match bool := false;
		ch varchar;
BEGIN 
	pattern := regexp_replace(pattern, '\W+', '', 'g');
	FOREACH ch IN ARRAY regexp_split_to_array(pattern, '')
	LOOP
	  new_pattern := CONCAT(pattern,ch,'%');
	END LOOP;
	is_match := (string ILIKE new_pattern);
	return is_match;
END
$$;


--
-- Name: geom_contains_geom(public.geometry, public.geometry, real); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.geom_contains_geom(containing_geom public.geometry, contains_geom public.geometry, threshold real) RETURNS TABLE(is_match boolean, error_percentage real)
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN QUERY
	SELECT 
		CASE WHEN a.error_percentage < threshold THEN true
			 ELSE false END AS is_match,
		a.error_percentage::real
	FROM (
		SELECT 
			b.error_percentage
		FROM (
			VALUES(ABS(1.00-(ST_AREA(ST_INTERSECTION(containing_geom,contains_geom))/ST_AREA(contains_geom))))
		) b (error_percentage)
	) a;
END
$$;


--
-- Name: geom_matches_geom(public.geometry, public.geometry, real); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.geom_matches_geom(containing_geom public.geometry, contains_geom public.geometry, threshold real) RETURNS TABLE(is_match boolean, error_percentage real)
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN QUERY
	SELECT 
		CASE WHEN a.error_percentage < threshold THEN true
			 ELSE false END AS is_match,
		a.error_percentage::real
	FROM (
		SELECT 
			b.error_percentage
		FROM (
			VALUES(ABS(1.00-(ST_AREA(ST_INTERSECTION(containing_geom,contains_geom))/ST_AREA(containing_geom))))
		) b (error_percentage)
	) a;
END
$$;


--
-- Name: get_def(character varying, character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.get_def(_schema character varying DEFAULT NULL::character varying, _object character varying DEFAULT NULL::character varying) RETURNS TABLE(object_type character varying, schema_name character varying, object_name character varying, language character varying, definition text, arguments text)
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN QUERY
	SELECT  
			CASE WHEN p.prokind = 'f' THEN 'Function'::varchar
				 WHEN p.prokind = 'p' THEN 'Procedure'::varchar
				 WHEN p.prokind = 'a' THEN 'Aggregate Function'::varchar
				 WHEN p.prokind = 'w' THEN 'Window Function'::varchar
				 END AS object_type,
			n.nspname::varchar AS schema_name,
	       	p.proname::varchar AS object_name,
	       	l.lanname::varchar AS language,
	       	CASE WHEN l.lanname = 'internal' THEN p.prosrc::text
	             ELSE pg_get_functiondef(p.oid)::text
	             END AS definition,
	        pg_get_function_arguments(p.oid)::text AS arguments
	from pg_proc p
	left join pg_namespace n on p.pronamespace = n.oid
	left join pg_language l on p.prolang = l.oid
	left join pg_type t on t.oid = p.prorettype 
	WHERE (n.nspname = _schema OR _schema IS NULL)
	  AND (p.proname = _object OR _object IS NULL)
	UNION ALL
	SELECT  
			CASE WHEN c.relkind = 'm' THEN 'Materialized View'::varchar
				 WHEN c.relkind = 'v' THEN 'View'::varchar
				 END AS object_type,
			n.nspname::varchar AS schema_name,
	        c.relname::varchar AS object_name,
	        'SQL'::varchar	  	AS language,
	        CASE WHEN c.relkind = 'v' THEN 'CREATE VIEW '||n.nspname||'.'||c.relname||' AS '||pg_get_viewdef(c.oid)::text||';'
	        	 WHEN c.relkind = 'm' THEN 'CREATE MATERIALIZED VIEW '||n.nspname||'.'||c.relname||' AS '||pg_get_viewdef(c.oid)::text||' WITH DATA;'
	        	 ELSE pg_get_viewdef(c.oid)::text
	        END AS definition,
	        null::text 		AS arguments
	FROM pg_catalog.pg_class c
	LEFT JOIN pg_catalog.pg_namespace n ON (n.oid = c.relnamespace)
	WHERE c.relkind IN ('m','v')
     AND (n.nspname = _schema OR _schema IS NULL)
	 AND (c.relname = _object OR _object IS NULL);
END
$$;


--
-- Name: isdate(text); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.isdate(text) RETURNS boolean
    LANGUAGE plpgsql IMMUTABLE STRICT
    AS $_$
DECLARE x timestamp;
BEGIN
    x = $1::timestamp;
    RETURN TRUE;
EXCEPTION WHEN others THEN
    RETURN FALSE;
END;
$_$;


--
-- Name: isnumeric(text); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.isnumeric(text) RETURNS boolean
    LANGUAGE plpgsql IMMUTABLE STRICT
    AS $_$
DECLARE x NUMERIC;
BEGIN
    x = $1::NUMERIC;
    RETURN TRUE;
EXCEPTION WHEN others THEN
    RETURN FALSE;
END;
$_$;


--
-- Name: script_fks(character varying, character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.script_fks(_schema character varying, _table character varying) RETURNS TABLE(script text)
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN QUERY
	SELECT 
		CONCAT('ALTER TABLE ',tc.table_schema::text,'.',tc.table_name::text,
		' DROP CONSTRAINT ',tc.constraint_name::text,';') AS script
    FROM information_schema.table_constraints tc
       INNER JOIN information_schema.key_column_usage k ON tc.constraint_name = k.constraint_name 
	INNER JOIN information_schema.constraint_column_usage cc ON tc.constraint_name = cc.constraint_name 
    WHERE tc.constraint_type = 'FOREIGN KEY'
    AND cc.table_schema::varchar = _schema 
    AND cc.table_name::varchar = _table
    UNION ALL
    SELECT 
		CONCAT('ALTER TABLE ',tc.table_schema::text,'.',tc.table_name::text,
			  ' ADD CONSTRAINT ',tc.constraint_name::text,' FOREIGN KEY (',k.column_name,') REFERENCES ',cc.table_schema,'.',cc.table_name,'(',cc.column_name,');') AS	script
    FROM information_schema.table_constraints tc
    INNER JOIN information_schema.key_column_usage k ON tc.constraint_name = k.constraint_name 
	INNER JOIN information_schema.constraint_column_usage cc ON tc.constraint_name = cc.constraint_name 
    WHERE tc.constraint_type = 'FOREIGN KEY'
    AND cc.table_schema::varchar = _schema 
    AND cc.table_name::varchar = _table;
END;	
$$;


--
-- Name: script_table_fks(character varying, character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.script_table_fks(_schema character varying, _table character varying) RETURNS TABLE(script text)
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN QUERY
	SELECT 
		CONCAT('ALTER TABLE ',tc.table_schema::text,'.',tc.table_name::text,
		' DROP CONSTRAINT ',tc.constraint_name::text,';') AS script
    FROM information_schema.table_constraints tc
       INNER JOIN information_schema.key_column_usage k ON tc.constraint_name = k.constraint_name 
	INNER JOIN information_schema.constraint_column_usage cc ON tc.constraint_name = cc.constraint_name 
    WHERE tc.constraint_type = 'FOREIGN KEY'
    AND tc.table_schema::varchar = _schema 
    AND tc.table_name::varchar = _table
    UNION ALL
    SELECT 
		CONCAT('ALTER TABLE ',tc.table_schema::text,'.',tc.table_name::text,
			  ' ADD CONSTRAINT ',tc.constraint_name::text,' FOREIGN KEY (',k.column_name,') REFERENCES ',cc.table_schema,'.',cc.table_name,'(',cc.column_name,');') AS	script
    FROM information_schema.table_constraints tc
    INNER JOIN information_schema.key_column_usage k ON tc.constraint_name = k.constraint_name 
	INNER JOIN information_schema.constraint_column_usage cc ON tc.constraint_name = cc.constraint_name 
    WHERE tc.constraint_type = 'FOREIGN KEY'
    AND tc.table_schema::varchar = _schema 
    AND tc.table_name::varchar = _table;
END;	
$$;


--
-- Name: to_seconds(text); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.to_seconds(t text) RETURNS integer
    LANGUAGE plpgsql
    AS $$ 
DECLARE 
    hs INTEGER;
    ms INTEGER;
    s INTEGER;
BEGIN
    SELECT (EXTRACT( HOUR FROM  t::time) * 60*60) INTO hs; 
    SELECT (EXTRACT (MINUTES FROM t::time) * 60) INTO ms;
    SELECT (EXTRACT (SECONDS from t::time)) INTO s;
    SELECT (hs + ms + s) INTO s;
    RETURN s;
END;
$$;


--
-- Name: to_seconds(time without time zone); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.to_seconds(t time without time zone) RETURNS integer
    LANGUAGE plpgsql
    AS $$ 
BEGIN
    RETURN util.to_seconds(t::text);
END;
$$;


--
-- Name: try_cast_bool(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_bool(p_in character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::bool;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_date(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_date(p_in character varying) RETURNS date
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::date;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_float4(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_float4(p_in character varying) RETURNS real
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::float4;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_float8(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_float8(p_in character varying) RETURNS double precision
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::float8;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_int4(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_int4(p_in character varying) RETURNS integer
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::numeric::integer;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_timestamp(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_timestamp(p_in character varying) RETURNS timestamp without time zone
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::timestamp;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_uuid(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_uuid(p_in character varying) RETURNS uuid
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN p_in::uuid;
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;


--
-- Name: try_cast_xml(character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_cast_xml(p_in character varying) RETURNS xml
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN CASE WHEN p_in IS NULL THEN NULL 
	  			  WHEN p_in = '' THEN NULL
	  			  WHEN p_in::xml IS DOCUMENT THEN p_in::xml
	  			  ELSE NULL END;
EXCEPTION 
    WHEN others THEN RETURN NULL;
  END;
$$;


--
-- Name: try_sha256(text); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.try_sha256(t text) RETURNS bytea
    LANGUAGE plpgsql
    AS $$
BEGIN
	RETURN SHA256(t::bytea);
EXCEPTION 
    WHEN others THEN RETURN null;
END;
$$;


--
-- Name: wkt_to_geom(text, character varying); Type: FUNCTION; Schema: util; Owner: -
--

CREATE FUNCTION util.wkt_to_geom(p_in text, srid_in character varying) RETURNS public.geometry
    LANGUAGE plpgsql
    AS $$
  BEGIN
	  RETURN st_geomfromewkt(CONCAT('SRID=',srid_in,';',p_in));
EXCEPTION 
    WHEN others THEN RETURN null;
  END;
$$;
