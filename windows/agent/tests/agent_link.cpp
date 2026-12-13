#define HARBOR_TEST_AGENT_LINK
#include "../agent_link.hpp"
#include <cassert>

int main(int argc,char** argv) {
    assert(argc==3 && !ngtcp2_crypto_ossl_init());
    auto leaf=[](const char* name) {
        BIO* file=BIO_new_file(name,"r");
        assert(file);
        auto result=PEM_read_bio_X509(file,nullptr,nullptr,nullptr);
        BIO_free(file);
        assert(result);
        return result;
    };
    auto client=leaf("client.pem"),server=leaf("server.pem");
    BIO* file=BIO_new_file("client.key","r");
    assert(file);
    auto key=PEM_read_bio_PrivateKey(file,nullptr,nullptr,nullptr);
    BIO_free(file);
    assert(key);
    hb_agent_pair grant{.version=1,.action=HB_PAIR_GRANTED,.ip={10,0,0,1}};
    uint16_t port=htons(atoi(argv[1]));
    memcpy(grant.port,&port,2);
    for (unsigned i=0;i<16;i++) grant.nonce[i]=i+1;
    unsigned n=0;
    assert(X509_digest(client,EVP_sha256(),grant.agent,&n) && n==32);
    assert(X509_digest(server,EVP_sha256(),grant.mac,&n) && n==32);
    {
        harbor::AgentLink link;
        grant.action=HB_PAIR_WAIT;
        assert(!link.open(grant,client,key));
        grant.action=HB_PAIR_GRANTED;
        assert(link.open(grant,client,key));
        const auto start=harbor::stamp();
        while (!link.ready() && link.pump()) {}
        if (!strcmp(argv[2],"reject")) {
            assert(!link.ready() && link.nonceMismatch() && harbor::stamp()-start<2*NGTCP2_SECONDS);
        } else {
            assert(link.ready());
            while (harbor::stamp()-start<NGTCP2_SECONDS) assert(link.pump());
        }
    }
    X509_free(client);
    X509_free(server);
    EVP_PKEY_free(key);
    ngtcp2_crypto_ossl_free();
}
