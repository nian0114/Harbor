#define HARBOR_TEST_AGENT_LINK
#include "../agent_link.hpp"
#include <cassert>

int main(int argc,char** argv) {
    assert(argc==3 && !ngtcp2_crypto_ossl_init());
    {
        harbor::AgentLink link;
        link.setCapability({3,1,120,7,42},{1920,1080});
        auto standalone=link.testHeartbeat(3);
        assert(standalone[1]==1 && standalone[2]==120 && standalone[3]==1);
        auto first=link.testHeartbeat(2);
        assert(first[1]==1 && first[2]==120);
        link.setCapability({3,2,60,4,19},{640,360});
        auto report=link.testHeartbeat(3);
        assert(report[1]==1 && report[2]==120 && report[3]==1 && report[4]==42);
        auto reason=link.testHeartbeat(3);
        assert(reason[1]==1 && reason[2]==120 && reason[3]==7 && reason[4]==42);
        const std::array<uint8_t,16> hd{4,1,120,1,128,7,56,4};
        assert(link.testHeartbeat(3)==hd);
        assert(link.testHeartbeat(3)[2]==60);
        auto second=link.testHeartbeat(2);
        assert(second[1]==2 && second[2]==60);
        assert(link.testHeartbeat(3)[3]==0);
        assert(link.testHeartbeat(3)[3]==4);
        const std::array<uint8_t,16> small{4,2,60,1,128,2,104,1};
        assert(link.testHeartbeat(3)==small);
    }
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
        link.setCapability({3,1,60,7,4,5,6,7,8,9,10,11,12,13,14,15},{1920,1080});
        grant.action=HB_PAIR_WAIT;
        assert(!link.open(grant,client,key));
        grant.action=HB_PAIR_GRANTED;
        assert(link.open(grant,client,key));
        assert(!link.submit({1,2,3}));
        const auto start=harbor::stamp();
        while (!link.ready() && link.pump()) {}
        if (!strcmp(argv[2],"reject")) {
            assert(!link.ready() && link.nonceMismatch() && harbor::stamp()-start<2*NGTCP2_SECONDS);
        } else {
            assert(link.ready());
            while (!link.takeKeyRequest()) assert(link.pump());
            assert(!link.takeKeyRequest());
            assert(link.takeFeedback()==0x13 && !link.takeFeedback());
            assert(!link.submit({}));
            if (!strcmp(argv[2],"stall")) {
                link.stallPicture=true;
                auto submitted=harbor::stamp();
                assert(link.submit(std::vector<uint8_t>(65536,1)));
                while (link.pump()) assert(harbor::stamp()-submitted<2*NGTCP2_SECONDS);
                auto now=harbor::stamp();
                assert(link.pictureExpired(now) && now-submitted<2*NGTCP2_SECONDS);
            } else {
                for (unsigned i=1;i<=8;i++) {
                    while (!link.writable()) assert(link.pump());
                    auto before=harbor::stamp();
                    assert(link.submit(std::vector<uint8_t>(65536+i,i)));
                    if (i==1) assert(!link.pictureExpired(before+NGTCP2_SECONDS-1));
                    assert(link.pictureExpired(harbor::stamp()+NGTCP2_SECONDS));
                    assert(!link.writable());
                }
                while (link.retainedBytes() && harbor::stamp()-start<2*NGTCP2_SECONDS) assert(link.pump());
                assert(!link.retainedBytes());
                assert(!link.pictureExpired(harbor::stamp()+NGTCP2_SECONDS));
            }
        }
    }
    X509_free(client);
    X509_free(server);
    EVP_PKEY_free(key);
    ngtcp2_crypto_ossl_free();
}
