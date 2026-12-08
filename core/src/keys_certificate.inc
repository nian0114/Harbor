/* OpenSSH user certificate validation. The server remains the CA trust and
 * principal authorization authority; this checks integrity, key binding and time. */
static int rb_u64(rbuf *r,uint64_t *out)
{
    uint32_t hi,lo;if(!rb_u32(r,&hi)||!rb_u32(r,&lo))return 0;
    *out=((uint64_t)hi<<32)|lo;return 1;
}
static int rb_text(rbuf *r,char *out,size_t cap)
{
    const unsigned char *p;size_t n;
    if(!rb_str(r,&p,&n)||n>=cap||memchr(p,0,n))return 0;
    memcpy(out,p,n);out[n]=0;return 1;
}
static unsigned char *public_decode(const char *line,size_t *len)
{
    if(!line||strlen(line)>131072)return NULL;
    const char *space=strchr(line,' ');if(!space)return NULL;
    while(*space==' ')space++;
    size_t n=strcspn(space," \t\r\n");if(!n)return NULL;
    unsigned char *blob=malloc(n);if(!blob)return NULL;
    if(sodium_base642bin(blob,n,space,n,NULL,len,NULL,sodium_base64_VARIANT_ORIGINAL)!=0){free(blob);return NULL;}
    /* Never accept a text algorithm that disagrees with the wire blob. */
    rbuf r={blob,*len,0};const unsigned char *alg;size_t al;
    if(!rb_str(&r,&alg,&al)||al!=(size_t)(strchr(line,' ')-line)||memcmp(alg,line,al)){free(blob);return NULL;}
    return blob;
}
static EVP_PKEY *certificate_ca_key(const unsigned char *blob,size_t len)
{
    rbuf r={blob,len,0};char alg[80];const unsigned char *p,*q;size_t pn,qn;
    EVP_PKEY *key=NULL;EVP_PKEY_CTX *ctx=NULL;OSSL_PARAM_BLD *build=NULL;OSSL_PARAM *params=NULL;
    BIGNUM *e=NULL,*n=NULL;
    if(!rb_text(&r,alg,sizeof alg))return NULL;
    if(!strcmp(alg,"ssh-ed25519")) {
        if(rb_str(&r,&p,&pn)&&pn==32&&!r.len)key=EVP_PKEY_new_raw_public_key(EVP_PKEY_ED25519,NULL,p,pn);
        return key;
    }
    build=OSSL_PARAM_BLD_new();if(!build)return NULL;
    if(!strcmp(alg,"ssh-rsa")) {
        if(!rb_str(&r,&p,&pn)||!rb_str(&r,&q,&qn)||r.len||pn>16||qn>1025)goto out;
        e=BN_bin2bn(p,(int)pn,NULL);n=BN_bin2bn(q,(int)qn,NULL);
        if(!e||!n||BN_num_bits(n)<2048||!OSSL_PARAM_BLD_push_BN(build,OSSL_PKEY_PARAM_RSA_E,e)||!OSSL_PARAM_BLD_push_BN(build,OSSL_PKEY_PARAM_RSA_N,n))goto out;
        ctx=EVP_PKEY_CTX_new_from_name(NULL,"RSA",NULL);
    } else if(!strncmp(alg,"ecdsa-sha2-nistp",16)) {
        char curve[24];if(!rb_text(&r,curve,sizeof curve)||!rb_str(&r,&p,&pn)||r.len)goto out;
        const char *group=!strcmp(curve,"nistp256")?"prime256v1":!strcmp(curve,"nistp384")?"secp384r1":!strcmp(curve,"nistp521")?"secp521r1":NULL;
        if(!group||strcmp(alg+11,curve)||!OSSL_PARAM_BLD_push_utf8_string(build,OSSL_PKEY_PARAM_GROUP_NAME,group,0)||!OSSL_PARAM_BLD_push_octet_string(build,OSSL_PKEY_PARAM_PUB_KEY,p,pn))goto out;
        ctx=EVP_PKEY_CTX_new_from_name(NULL,"EC",NULL);
    } else goto out;
    params=OSSL_PARAM_BLD_to_param(build);
    if(!ctx||!params||EVP_PKEY_fromdata_init(ctx)<=0||EVP_PKEY_fromdata(ctx,&key,EVP_PKEY_PUBLIC_KEY,params)<=0){EVP_PKEY_free(key);key=NULL;}
out:
    EVP_PKEY_CTX_free(ctx);OSSL_PARAM_free(params);OSSL_PARAM_BLD_free(build);BN_free(e);BN_free(n);return key;
}
static int certificate_signature(const unsigned char *ca,size_t ca_len,
                                  const unsigned char *sig,size_t sig_len,
                                  const unsigned char *message,size_t message_len)
{
    EVP_PKEY *key=certificate_ca_key(ca,ca_len);if(!key)return 0;
    rbuf r={sig,sig_len,0};char alg[80];const unsigned char *raw;size_t raw_len;
    const EVP_MD *md=NULL;unsigned char *der=NULL;int ok=0;
    if(!rb_text(&r,alg,sizeof alg)||!rb_str(&r,&raw,&raw_len)||r.len)goto out;
    int kind=EVP_PKEY_base_id(key);
    if(!strcmp(alg,"ssh-ed25519")&&kind==EVP_PKEY_ED25519){if(raw_len!=64)goto out;}
    else if(!strcmp(alg,"rsa-sha2-256")&&kind==EVP_PKEY_RSA)md=EVP_sha256();
    else if(!strcmp(alg,"rsa-sha2-512")&&kind==EVP_PKEY_RSA)md=EVP_sha512();
    else if(!strncmp(alg,"ecdsa-sha2-nistp",16)&&kind==EVP_PKEY_EC) {
        int bits=EVP_PKEY_bits(key);
        const char *expected=bits==256?"ecdsa-sha2-nistp256":bits==384?"ecdsa-sha2-nistp384":bits==521?"ecdsa-sha2-nistp521":NULL;
        if(!expected||strcmp(expected,alg))goto out;
        md=bits==256?EVP_sha256():bits==384?EVP_sha384():EVP_sha512();
        rbuf pair={raw,raw_len,0};const unsigned char *a,*b;size_t an,bn;
        if(!rb_str(&pair,&a,&an)||!rb_str(&pair,&b,&bn)||pair.len||an>67||bn>67)goto out;
        ECDSA_SIG *es=ECDSA_SIG_new();BIGNUM *x=BN_bin2bn(a,(int)an,NULL),*y=BN_bin2bn(b,(int)bn,NULL);
        if(!es||!x||!y||!ECDSA_SIG_set0(es,x,y)){ECDSA_SIG_free(es);BN_free(x);BN_free(y);goto out;}
        int n=i2d_ECDSA_SIG(es,&der);ECDSA_SIG_free(es);if(n<=0)goto out;
        raw=der;raw_len=(size_t)n;
    } else goto out;
    EVP_MD_CTX *ctx=EVP_MD_CTX_new();
    if(ctx){ok=EVP_DigestVerifyInit(ctx,NULL,md,NULL,key)==1&&EVP_DigestVerify(ctx,raw,raw_len,message,message_len)==1;EVP_MD_CTX_free(ctx);}
out:
    OPENSSL_free(der);EVP_PKEY_free(key);return ok;
}

void hb_key_certificate_clear(hb_key_certificate *info)
{
    if(!info)return;free(info->public_line);free(info->principals);free(info->key_id);free(info->ca_fingerprint);memset(info,0,sizeof *info);
}
hb_err hb_key_certificate_inspect(const char *line,const char *expected,
                                   uint64_t now,hb_key_certificate *out)
{
    if(!out)return HB_ERR_INVALID;memset(out,0,sizeof *out);
    size_t len=0,expected_len=0;unsigned char *blob=public_decode(line,&len),*base=public_decode(expected,&expected_len);
    hb_err err=HB_ERR_INVALID;wbuf pub={0},principals={0};
    if(!blob||!base)goto done;
    rbuf r={blob,len,0};char alg[100],id[4097];
    if(!rb_text(&r,alg,sizeof alg)||!rb_skip_str(&r))goto done; /* nonce */
    const char *plain=NULL;int fields=0;
    if(!strcmp(alg,"ssh-ed25519-cert-v01@openssh.com")){plain="ssh-ed25519";fields=1;}
    else if(!strcmp(alg,"ssh-rsa-cert-v01@openssh.com")){plain="ssh-rsa";fields=2;}
    else if(!strcmp(alg,"sk-ssh-ed25519-cert-v01@openssh.com")){plain="sk-ssh-ed25519@openssh.com";fields=2;}
    else if(!strcmp(alg,"ecdsa-sha2-nistp256-cert-v01@openssh.com")){plain="ecdsa-sha2-nistp256";fields=2;}
    else if(!strcmp(alg,"ecdsa-sha2-nistp384-cert-v01@openssh.com")){plain="ecdsa-sha2-nistp384";fields=2;}
    else if(!strcmp(alg,"ecdsa-sha2-nistp521-cert-v01@openssh.com")){plain="ecdsa-sha2-nistp521";fields=2;}
    if(!plain||!wb_cstr(&pub,plain))goto done;
    for(int i=0;i<fields;i++){const unsigned char *p;size_t n;if(!rb_str(&r,&p,&n)||!wb_str(&pub,p,n))goto done;}
    if(pub.len!=expected_len||memcmp(pub.b,base,pub.len))goto done;
    uint32_t type;const unsigned char *p,*ca,*sig;size_t n,ca_len,sig_len;
    if(!rb_u64(&r,&out->serial)||!rb_u32(&r,&type)||type!=1||!rb_text(&r,id,sizeof id)||!rb_str(&r,&p,&n))goto done;
    rbuf names={p,n,0};unsigned int count=0;
    while(names.len){char name[1025];if(++count>256||!rb_text(&names,name,sizeof name))goto done;
        for(const unsigned char *c=(const unsigned char *)name;*c;c++)if(*c<32||*c==127)goto done;
        if(principals.len&&!wb_put(&principals,", ",2))goto done;
        if(!wb_put(&principals,name,strlen(name)))goto done;
    }
    if(!rb_u64(&r,&out->valid_after)||!rb_u64(&r,&out->valid_before)||out->valid_after>now||out->valid_before<=now||out->valid_before<=out->valid_after)goto done;
    /* Critical options / extensions / reserved remain server-enforced. */
    if(!rb_skip_str(&r)||!rb_skip_str(&r)||!rb_skip_str(&r)||!rb_str(&r,&ca,&ca_len))goto done;
    size_t signed_len=(size_t)(r.p-blob);
    if(!rb_str(&r,&sig,&sig_len)||r.len||!certificate_signature(ca,ca_len,sig,sig_len,blob,signed_len))goto done;
    if(!wb_put(&principals,"",1)){err=HB_ERR_NOMEM;goto done;}
    /* Normalize to one public key line, discarding untrusted comments. */
    char *b64=b64_enc(blob,len);if(!b64){err=HB_ERR_NOMEM;goto done;}
    out->public_line=malloc(strlen(alg)+strlen(b64)+2);
    if(out->public_line)sprintf(out->public_line,"%s %s",alg,b64);free(b64);
    out->principals=strdup((char *)principals.b);out->key_id=strdup(id);
    out->ca_fingerprint=hb_ssh_fingerprint_sha256(ca,ca_len);
    err=out->public_line&&out->principals&&out->key_id&&out->ca_fingerprint?HB_OK:HB_ERR_NOMEM;
done:
    free(blob);free(base);wb_free(&pub,0);wb_free(&principals,0);
    if(err!=HB_OK)hb_key_certificate_clear(out);return err;
}
