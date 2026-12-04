// Development fixture only. Fixed policy/paths; no command/profile arguments.
#include <sandbox.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
static const char policy[]=__POLICY__;
static const char candidate[]=__CHILD__;
static const char resultPath[]=__RESULT__;
static const double seconds=__SECONDS__;
static const int ackFD=__ACK_FD__;
static const int fault=__FAULT__;
static uint64_t startSeconds=0,startMicros=0;
static volatile sig_atomic_t stopping=0;
static int emptyGroupSignals=0;
static mach_timebase_info_data_t timebase;
static void stop(int ignored){(void)ignored;stopping=1;}
static double now(void){return (double)mach_continuous_time()*timebase.numer/timebase.denom/1e9;}
static int record(int fd,const char *state,pid_t child,int status,int cleanup){
 char text[512];int n=snprintf(text,sizeof(text),"{\"state\":\"%s\",\"pid\":%d,\"supervisor\":%d,\"status\":%d,\"cleanupError\":%d,\"emptyGroupSignals\":%d,\"startSeconds\":%llu,\"startMicros\":%llu}\n",state,child,getpid(),status,cleanup,emptyGroupSignals,(unsigned long long)startSeconds,(unsigned long long)startMicros);
 if(n<=0||n>=(int)sizeof(text))return -1;
 int off=0;while(off<n){ssize_t wrote=write(fd,text+off,(size_t)(n-off));if(wrote<0&&errno==EINTR)continue;if(wrote<=0)return -1;off+=(int)wrote;}
 return fsync(fd);
}
static int noLiveMembers(pid_t group){
 // proc_listpgrppids returns a PID COUNT (not bytes) on the installed macOS.
 pid_t members[128];int count=proc_listpgrppids(group,members,sizeof(members));
 if(count!=1||members[0]!=group)return 0;
 siginfo_t info={0};
 return waitid(P_PID,(id_t)group,&info,WEXITED|WNOHANG|WNOWAIT)==0&&info.si_pid==group;
}
static int sendSignal(pid_t child,int sig,int group){
 if(kill(group?-child:child,sig)==0||errno==ESRCH)return 0;
 int error=errno;
 // Darwin excludes zombies from group signalling and returns EPERM if none live.
 // Verify ONLY this pinned group; never suppress a genuine permission failure.
 if(error==EPERM&&group&&noLiveMembers(child)){emptyGroupSignals++;return 0;}
 return error;
}
int main(void){
 if(mach_timebase_info(&timebase)!=KERN_SUCCESS||!timebase.denom)return 19;
 int fd=open(resultPath,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);if(fd<0)return 20;
 struct sigaction sa={0},normal={0},ignored={0};sa.sa_handler=stop;normal.sa_handler=SIG_DFL;ignored.sa_handler=SIG_IGN;
 if(sigemptyset(&sa.sa_mask)||sigemptyset(&normal.sa_mask)||sigaction(SIGTERM,&sa,NULL)||sigaction(SIGINT,&sa,NULL)||sigaction(SIGCHLD,&normal,NULL)||sigaction(SIGPIPE,&ignored,NULL)){close(fd);return 25;}
 int pipeFD[2],goFD[2];if(pipe(goFD)){close(fd);return 26;}
 if(fcntl(ackFD,F_GETFD)<0||fcntl(ackFD,F_SETFL,O_NONBLOCK)||fcntl(ackFD,F_SETFD,FD_CLOEXEC)||fcntl(goFD[0],F_SETFD,FD_CLOEXEC)||fcntl(goFD[1],F_SETFD,FD_CLOEXEC)){close(fd);close(goFD[0]);close(goFD[1]);return 26;}
 if(pipe(pipeFD)){close(fd);return 26;}
 if(fcntl(pipeFD[0],F_SETFL,O_NONBLOCK)||fcntl(pipeFD[0],F_SETFD,FD_CLOEXEC)||fcntl(pipeFD[1],F_SETFD,FD_CLOEXEC)){close(fd);close(pipeFD[0]);close(pipeFD[1]);return 26;}
 pid_t parent=getpid();pid_t child=fork();
 if(child<0){record(fd,"forkFailed",0,errno,0);close(fd);close(pipeFD[0]);close(pipeFD[1]);return 23;}
 if(child==0){
  // C-only, single-threaded pre-exec bootstrap. No untrusted initializer runs here.
  int descriptorLimit=getdtablesize();if(descriptorLimit<3)_exit(46);
  close(fd);close(pipeFD[0]);close(goFD[1]);close(ackFD);
  if(setsid()!=getpid()||getppid()!=parent||sigaction(SIGTERM,&normal,NULL)||sigaction(SIGINT,&normal,NULL)||sigaction(SIGPIPE,&normal,NULL))_exit(40);
  struct rlimit cpu={10,10},files={16777216,16777216},fds={128,128};
  if(setrlimit(RLIMIT_CPU,&cpu)||setrlimit(RLIMIT_FSIZE,&files)||setrlimit(RLIMIT_NOFILE,&fds))_exit(41);
  char *error=NULL;if(sandbox_init(policy,0,&error)){if(error)sandbox_free_error(error);_exit(42);}
  if(getppid()!=parent)_exit(43);
  if(write(pipeFD[1],"R",1)!=1)_exit(44);
  char release=0;ssize_t received;do{received=read(goFD[0],&release,1);}while(received<0&&errno==EINTR);
  if(received!=1||release!='G'||getppid()!=parent)_exit(48);
  // All non-standard descriptors, including control pipe, close before candidate.
  for(int descriptor=3;descriptor<descriptorLimit;descriptor++){if(close(descriptor)!=0&&errno!=EBADF)_exit(47);}
  char *args[]={(char*)candidate,NULL};char *env[]={"PATH=/usr/bin:/bin",NULL};
  execve(candidate,args,env);_exit(45);
 }
 close(pipeFD[1]);close(goFD[0]);
 const char *state="exited";int status=0,cleanup=0,result=0,group=0,ready=0;
 double end=now()+seconds;
 for(;;){
  char byte;ssize_t n=read(pipeFD[0],&byte,1);
  if(n==1){if(byte!='R'||getpgid(child)!=child||getsid(child)!=child){state="identityFailed";result=29;}else{group=1;ready=1;}break;}
  if(n==0){state="setupFailed";result=33;break;}
  if(n<0&&errno!=EAGAIN&&errno!=EINTR){state="pipeFailed";result=34;break;}
  if(stopping||now()>=end){state=stopping?"cancelled":"timedOut";result=stopping?130:124;break;}
  usleep(1000);
 }
 if(close(pipeFD[0])){state="pipeFailed";result=34;ready=0;}
 struct proc_bsdinfo childInfo={0};
 if(ready&&(proc_pidinfo(child,PROC_PIDTBSDINFO,0,&childInfo,sizeof(childInfo))!=(int)sizeof(childInfo)||childInfo.pbi_ppid!=(uint32_t)parent)){state="identityFailed";result=29;ready=0;}
 if(ready){startSeconds=childInfo.pbi_start_tvsec;startMicros=childInfo.pbi_start_tvusec;}
 if(ready&&fault==1){record(fd,"beforeReadyFault",child,0,0);kill(getpid(),SIGKILL);}
 if(ready&&record(fd,"started",child,0,0)){state="reportFailed";result=28;ready=0;}
 if(ready){
  for(;;){char ack=0;ssize_t n=read(ackFD,&ack,1);
   if(n==1&&ack=='A')break;
   if(n==0||(n==1&&ack!='A')||(n<0&&errno!=EAGAIN&&errno!=EINTR)){state="monitorChannelFailed";result=35;ready=0;break;}
   if(stopping||now()>=end){state=stopping?"cancelled":"timedOut";result=stopping?130:124;ready=0;break;}
   usleep(1000);
  }
 }
 if(ready&&(stopping||now()>=end)){state=stopping?"cancelled":"timedOut";result=stopping?130:124;ready=0;}
 if(ready&&write(goFD[1],"G",1)!=1){state="releaseFailed";result=36;ready=0;}
 if(ready&&fault==2)kill(getpid(),SIGKILL);
 if(close(goFD[1])){state="pipeFailed";result=34;ready=0;}close(ackFD);
 if(ready)for(;;){
  siginfo_t info={0};int waited=waitid(P_PID,(id_t)child,&info,WEXITED|WNOHANG|WNOWAIT);
  if(waited<0){if(errno==EINTR)continue;state="waitFailed";result=30;break;}
  if(info.si_pid==child)break;
  if(stopping||now()>=end){state=stopping?"cancelled":"timedOut";result=stopping?130:124;break;}
  usleep(20000);
 }
 // The leader is still unreaped; it pins its PID/PGID until cleanup completes.
 if(getpgid(child)==child)group=1;
 cleanup=sendSignal(child,SIGTERM,group);usleep(150000);
 int killed=sendSignal(child,SIGKILL,group);if(!cleanup)cleanup=killed;
 pid_t reaped;do{reaped=waitpid(child,&status,0);}while(reaped<0&&errno==EINTR);
 if(reaped!=child&&!cleanup)cleanup=errno?errno:ECHILD;
 if(cleanup)result=31;
 if(result==0&&(!WIFEXITED(status)||WEXITSTATUS(status)!=0))result=32;
 if(record(fd,state,child,status,cleanup))result=28;
 if(close(fd))result=28;
 return result;
}
