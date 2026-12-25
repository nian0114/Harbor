/* OpenSSH sk-ssh-ed25519 stub: public key + RP + flags + opaque handle.
 * The signing private key stays on the authenticator. */
hb_err hb__key_sk_stub(const unsigned char pub[32],const char *application,
                       uint8_t flags,const unsigned char *handle,size_t len,
                       const char *comment,hb_key_info *out)
{
    if(!out)return HB_ERR_INVALID;memset(out,0,sizeof *out);
    if (hb_platform_probe(HB_PLATFORM_SECURE_KEY)) return HB_ERR_UNSUPPORTED;
    if(!pub||!application||strncmp(application,"ssh:",4)||strlen(application)>1024||!handle||!len||len>4096)return HB_ERR_INVALID;
    const char *alg="sk-ssh-ed25519@openssh.com";wbuf blob={0},secret={0};char *pem=NULL;hb_err e=HB_ERR_NOMEM;
    if(!wb_cstr(&blob,alg)||!wb_str(&blob,pub,32)||!wb_cstr(&blob,application)||
       !wb_put(&secret,blob.b,blob.len)||!wb_put(&secret,&flags,1)||!wb_str(&secret,handle,len)||!wb_str(&secret,"",0))goto out;
    e=write_v1(&blob,&secret,comment,&pem);
    if(e!=HB_OK)goto out;
    e=fill_info(out,alg,"ed25519-sk",256,blob.b,blob.len,comment);
    if(e==HB_OK){out->private_text=secret_copy((unsigned char *)pem,strlen(pem));if(!out->private_text)e=HB_ERR_NOMEM;}
out:
    if(pem){OPENSSL_cleanse(pem,strlen(pem));free(pem);}wb_free(&blob,0);wb_free(&secret,1);
    if(e!=HB_OK)hb_key_info_clear(out);return e;
}
void hb__key_sk_clear(hb_sk_key *key)
{
    if(!key)return;free(key->application);if(key->handle)sodium_free(key->handle);sodium_memzero(key,sizeof *key);
}
hb_err hb__key_sk_parse(const char *text,hb_sk_key *out)
{
    if (!out) return HB_ERR_INVALID;
    memset(out,0,sizeof *out);
    if (hb_platform_probe(HB_PLATFORM_SECURE_KEY)) return HB_ERR_UNSUPPORTED;
    if(!text||strlen(text)>1048576)return HB_ERR_INVALID;
    /* Decode the armored container. OpenSSH source-encrypted SK imports are
     * deliberately rejected: the Vault already encrypts newly created stubs. */
    const char *begin=strstr(text,"-----BEGIN OPENSSH PRIVATE KEY-----");
    const char *end=begin?strstr(begin,"-----END OPENSSH PRIVATE KEY-----"):NULL;
    if(!begin||!end)return HB_ERR_INVALID;begin+=strlen("-----BEGIN OPENSSH PRIVATE KEY-----");
    size_t cap=(size_t)(end-begin),len=0;unsigned char *decoded=sodium_malloc(cap+1);
    if(!decoded)return HB_ERR_NOMEM;
    hb_err e=HB_ERR_INVALID;
    if(sodium_base642bin(decoded,cap,begin,cap,"\r\n \t",&len,NULL,sodium_base64_VARIANT_ORIGINAL)!=0)goto done;
    rbuf r={decoded,len,0};const unsigned char *p,*pub,*secret;size_t pn,pub_len,secret_len;uint32_t n;
    if(!rb_get(&r,&p,15)||memcmp(p,"openssh-key-v1\0",15)||!rb_str(&r,&p,&pn))goto done;
    if(pn!=4||memcmp(p,"none",4)){e=HB_ERR_PASSPHRASE;goto done;}
    if(!rb_str(&r,&p,&pn)||pn!=4||memcmp(p,"none",4)||!rb_str(&r,&p,&pn)||pn||!rb_u32(&r,&n)||n!=1||!rb_str(&r,&pub,&pub_len)||!rb_str(&r,&secret,&secret_len)||r.len)goto done;
    rbuf s={secret,secret_len,0};uint32_t c1,c2;char alg[64],app[1025];
    if(!rb_u32(&s,&c1)||!rb_u32(&s,&c2)||c1!=c2||!rb_text(&s,alg,sizeof alg)||strcmp(alg,"sk-ssh-ed25519@openssh.com")||!rb_str(&s,&p,&pn)||pn!=32)goto done;
    memcpy(out->public_key,p,32);
    if(!rb_text(&s,app,sizeof app)||strncmp(app,"ssh:",4)||!rb_get(&s,&p,1))goto done;
    out->flags=*p;if(out->flags&~5)goto done;
    if(!rb_str(&s,&p,&pn)||!pn||pn>4096)goto done;
    out->application=strdup(app);out->handle=sodium_malloc(pn);out->handle_len=pn;
    if(!out->application||!out->handle){e=HB_ERR_NOMEM;goto done;}memcpy(out->handle,p,pn);
    if(!rb_skip_str(&s)||!rb_skip_str(&s))goto done; /* reserved + comment */
    for(size_t i=0;i<s.len;i++)if(s.p[i]!=(unsigned char)(i+1))goto done;
    wbuf expected={0};
    bool match=wb_cstr(&expected,alg)&&wb_str(&expected,out->public_key,32)&&wb_cstr(&expected,app)&&expected.len==pub_len&&!memcmp(expected.b,pub,pub_len);
    wb_free(&expected,0);if(!match)goto done;e=HB_OK;
done:
    sodium_free(decoded);if(e!=HB_OK)hb__key_sk_clear(out);return e;
}

unsigned char *hb__key_public_blob(const char *line,size_t *len){return public_decode(line,len);}
unsigned char *hb__sk_signature_encode(const unsigned char raw[64],uint8_t flags,uint32_t counter,size_t *len)
{
    wbuf w={0};if(!wb_str(&w,raw,64)||!wb_put(&w,&flags,1)||!wb_u32(&w,counter)){wb_free(&w,1);return NULL;}
    *len=w.len;return w.b;
}
