-- Applis à lien (لاكيس = app.html, Dépôt = depot.html) : reprendre son accès avec son code.
--
-- Sur un même téléphone, chaque navigateur (Safari, Chrome, navigateur intégré de WhatsApp…) garde ses
-- propres données : la clé créée à la première ouverture n'existe pas ailleurs, et le lien rouvert est
-- refusé (« lien_utilise »). Avec cette fonction, la personne rouvre son lien et retape le code choisi
-- à la première ouverture : ce navigateur reçoit une nouvelle clé et une session, l'ancienne clé ne
-- marche plus (toujours un seul accès à la fois). Mêmes empreintes que acces.ts (SHA-256 en hex).
-- Les codes faux comptent avec ceux de « ouvrir » : 5 bloquent l'accès. Un nouveau lien change le jeton,
-- donc l'ancien lien ne permet plus de reprendre. Chaque reprise laisse une alerte au super admin.
-- Appelée sans connexion (clé publique) par acces.js : le jeton du lien et le code font foi.
-- Sans code (p_pin vide), elle dit seulement si la reprise est possible : { etat: 'code' }, ou l'erreur.

CREATE OR REPLACE FUNCTION public.app_acces_reprendre(p_app text, p_jeton text, p_pin text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h text := lower(coalesce(p_jeton, ''));
  vid uuid; vactif boolean; a public.app_acces%rowtype;
  n int; appareil text; session text;
  tel text := left(regexp_replace(coalesce(current_setting('request.headers', true)::json ->> 'user-agent', ''), '\s+', ' ', 'g'), 160);
  emp text;
begin
  if p_app not in ('caisse', 'depot') or h !~ '^[0-9a-f]{64}$' then return jsonb_build_object('erreur', 'lien'); end if;
  emp := encode(sha256(convert_to(h, 'UTF8')), 'hex');
  if p_app = 'caisse' then select o.id, o.actif into vid, vactif from public.caisse_ouvriers o where o.app_token_hash = emp;
  else select d.id, d.actif into vid, vactif from public.mobilier_depot d where d.app_token_hash = emp; end if;
  if vid is null or not coalesce(vactif, false) then return jsonb_build_object('erreur', 'lien'); end if;
  select * into a from public.app_acces x where x.app = p_app and x.titulaire = vid for update;
  if not found or a.lien_utilise is null or a.pin_hash is null or a.pin_sel is null then return jsonb_build_object('erreur', 'lien_utilise'); end if;
  if a.bloque_le is not null then return jsonb_build_object('erreur', 'bloque'); end if;
  -- Sans code : dit seulement si la reprise est possible (rien n'est compté ni changé).
  if coalesce(p_pin, '') = '' then return jsonb_build_object('etat', 'code'); end if;
  if coalesce(p_pin, '') !~ '^\d{4}$' or encode(sha256(convert_to(a.pin_sel || p_pin, 'UTF8')), 'hex') <> a.pin_hash then
    n := coalesce(a.pin_essais, 0) + 1;
    if n >= 5 then
      update public.app_acces set pin_essais = n, bloque_le = now(), bloque_motif = '5 codes faux', session_hash = null, session_fin = null,
        alerte = 'Accès bloqué après 5 codes faux. Un nouveau lien le débloque.', alerte_le = now()
        where app = p_app and titulaire = vid;
      return jsonb_build_object('erreur', 'bloque');
    end if;
    update public.app_acces set pin_essais = n where app = p_app and titulaire = vid;
    return jsonb_build_object('erreur', 'pin', 'restants', 5 - n);
  end if;
  appareil := encode(extensions.gen_random_bytes(32), 'hex');
  session := encode(extensions.gen_random_bytes(32), 'hex');
  update public.app_acces set
    appareil_hash = encode(sha256(convert_to(appareil, 'UTF8')), 'hex'), appareil_info = nullif(tel, ''), pin_essais = 0,
    session_hash = encode(sha256(convert_to(session, 'UTF8')), 'hex'), session_fin = now() + interval '12 hours',
    derniere_ouverture = now(),
    alerte = 'Accès repris avec le code sur un autre navigateur ou téléphone (' || coalesce(nullif(tel, ''), 'inconnu') || '). L''ancien n''a plus l''accès.',
    alerte_le = now()
    where app = p_app and titulaire = vid;
  return jsonb_build_object('appareil', appareil, 'session', session);
end $function$;

REVOKE ALL ON FUNCTION public.app_acces_reprendre(text, text, text) FROM public;
GRANT EXECUTE ON FUNCTION public.app_acces_reprendre(text, text, text) TO anon, authenticated;
