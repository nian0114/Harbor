/* Actual production credential callback: unattended challenges must return,
 * never publish a prompt or repeat a rejected saved credential. */
#include "../src/rd_rdp.c"
#include "test.h"
#include <fcntl.h>

int main(void)
{
    CHECK_EQ_INT(hb_core_init(),0);
    hb_rd rd={0};rd.o.noninteractive=true;rd.o.user="fixture";rd.o.domain="fixture-domain";
    rd_rdp be={.rd=&rd};rd.be=&be;rdpContext context={0};freerdp instance={.context=&context};
    rdp_map_put(&context,&rd);pthread_mutex_init(&rd.ev_mu,NULL);
    int events[2];CHECK_EQ_INT(pipe(events),0);rd.ev_r=events[0];rd.ev_w=events[1];
    fcntl(rd.ev_r,F_SETFL,O_NONBLOCK);fcntl(rd.ev_w,F_SETFL,O_NONBLOCK);
    char *user=NULL,*password=NULL,*domain=NULL;
    CHECK(!rdp_authenticate(&instance,&user,&password,&domain,0));
    CHECK(user==NULL&&password==NULL&&domain==NULL);
    rd.password=hb_secret_strdup("isolated saved credential");
    CHECK(rdp_authenticate(&instance,&user,&password,&domain,0));
    CHECK_EQ_STR(user,"fixture");CHECK_EQ_STR(domain,"fixture-domain");CHECK_EQ_STR(password,"isolated saved credential");
    free(user);free(domain);sodium_memzero(password,strlen(password));free(password);user=NULL;domain=NULL;password=NULL;
    CHECK(!rdp_authenticate(&instance,&user,&password,&domain,0));
    CHECK(user==NULL&&password==NULL&&domain==NULL);
    hb_rd_event ev;while(hb_rd_next_event(&rd,&ev)){
        CHECK(ev.type!=HB_RD_EV_PROMPT&&ev.type!=HB_RD_EV_CERT);hb_rd_event_clear(&ev);
    }
    hb__rd_wipe_password(&rd);rdp_map_del(&context);
    close(rd.ev_r);close(rd.ev_w);pthread_mutex_destroy(&rd.ev_mu);
    printf("rd_rdp_unattended: %d checks, %d failures\n",hb_t_checks,hb_t_failures);
    TEST_RETURN();
}
