#include "harbor/agent.h"
#include <string.h>
int main(int argc,char **argv)
{
    if(argc==3&&!strcmp(argv[1],"--agent-supervise"))return hb_agent_supervise(argv[2]);
    return argc>1?hb_agent_askpass(argv[argc-1]):1;
}
