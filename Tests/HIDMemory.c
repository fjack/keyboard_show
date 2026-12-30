#include "KeyboardHID.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

// Offline encoder tests only. There are no calls opening or accessing a USB device.
int main(void) {
    for(unsigned usage=0;usage<=0xffff;usage++) {
        int expected=usage>=0x46 && usage<=0x48 ? (int)(usage-0x46) : -1;
        assert(ks_shortcut_column(7,usage)==expected);
        assert(ks_shortcut_column(1,usage)==-1);
        assert(ks_shortcut_column(12,usage)==-1);
    }
    assert(ks_shortcut_open(NULL,NULL,NULL)==KS_UNEXPECTED);
    assert(ks_shortcut_check(NULL)==KS_DISCONNECTED);
    ks_shortcut_close(NULL);
    uint8_t bytes[384],out[64],combined[392],light[] = {1,2,4,7,102,217,255};
    for(unsigned n=0;n<256;n++) {
        for(unsigned i=0;i<384;i++)bytes[i]=(uint8_t)(n+i*3);
        for(unsigned p=0;p<7;p++){
            memset(out,0xcc,sizeof out);
            assert(ks_encode_page(bytes,sizeof bytes,p,out,sizeof out)==KS_OK);
            assert(out[0]==12 && out[4]==p && out[7]==114-p);
            memcpy(combined+56*p,out+8,56);
        }
        assert(memcmp(bytes,combined,384)==0);
        for(unsigned i=384;i<392;i++)assert(combined[i]==0);
        uint8_t sample[7]={19,2,4,4,255,(uint8_t)n,0};
        assert(ks_encode_light(sample,7,out,64)==KS_OK);
        assert(!memcmp(sample,out+1,7));
        unsigned sum=0;
        for(unsigned i=0;i<64;i++)sum+=out[i];
        assert(sum%256==255);
    }
    uint8_t levels[3] = {0,0,0};
    for(unsigned k=0;k<256;k++){
        for(unsigned slot=0;slot<3;slot++){
            levels[slot]=(uint8_t)k;
            int status=ks_encode_columns(levels,3,out,64);
            if(k>3 && k!=6 && !(slot==1 && k==5))assert(status==KS_UNSUPPORTED);
            else {
                assert(status==KS_OK && out[7]==242 && out[0]==13);
                for(unsigned j=8;j<64;j++)
                    assert(out[j]==(j>=31?0:(j==23+slot?6-k:6)));
            }
            levels[slot]=0;
        }
    }
    uint8_t bars[7]={19,2,4,4,255,255,255};
    assert(ks_light_set(NULL,light,bars,7,levels,2)==KS_UNSUPPORTED);
    assert(ks_light_set(NULL,bars,light,7,levels,3)==KS_UNSUPPORTED);
    assert(ks_light_set(NULL,light,bars,7,levels,3)==KS_DISCONNECTED);
    assert(ks_light_set(NULL,bars,light,7,NULL,0)==KS_DISCONNECTED);
    // Presets are allowed as the expected state of a switch to bars, never
    // as arbitrary output. This includes mode 15 and its second bank.
    uint8_t circle[7]={15,4,4,0x17,255,69,245};
    assert(ks_light_set(NULL,circle,bars,7,levels,3)==KS_DISCONNECTED);
    assert(ks_light_set(NULL,bars,circle,7,NULL,0)==KS_UNSUPPORTED);
    assert(ks_light_set(NULL,circle,light,7,NULL,0)==KS_UNSUPPORTED);
    assert(ks_encode_light(circle,7,out,64)==KS_UNSUPPORTED);
    for(unsigned n=0;n<256;n++){
        circle[0]=(uint8_t)n;
        assert(ks_light_set(NULL,circle,bars,7,levels,3)==(n<=19?KS_DISCONNECTED:KS_UNSUPPORTED));
    }
    assert(ks_registry_id(NULL)==KS_UNEXPECTED);
    assert(ks_encode_columns(NULL,3,out,64)==KS_UNEXPECTED);
    assert(ks_encode_columns(levels,3,NULL,64)==KS_UNEXPECTED);
    assert(ks_columns_set(NULL,light,7,levels,3)==KS_UNSUPPORTED);
    for(size_t n=0;n<512;n++) {
        if(n!=3)assert(ks_encode_columns(levels,n,out,64)==KS_UNEXPECTED);
        if(n!=64)assert(ks_encode_columns(levels,3,out,n)==KS_UNEXPECTED);
        if(n!=384)assert(ks_encode_page(bytes,n,0,out,64)!=0);
        if(n!=7)assert(ks_encode_light(light,n,out,64)!=0);
        if(n!=64) {
            assert(ks_encode_page(bytes,384,0,out,n)!=0);
            assert(ks_encode_light(light,7,out,n)!=0);
        }
    }
    assert(ks_encode_page(bytes,384,UINT32_MAX,out,64)!=0);
    assert(ks_encode_page(NULL,384,1,out,64)!=0);
    assert(ks_encode_page(bytes,384,1,NULL,64)!=0);
    assert(ks_encode_light(NULL,7,out,64)!=0);
    assert(ks_encode_light(light,7,NULL,64)!=0);
    assert(ks_board_read(NULL,NULL,7,bytes,384)==KS_UNEXPECTED);
    assert(ks_board_read(NULL,light,6,bytes,384)==KS_UNEXPECTED);
    assert(ks_board_read(NULL,light,7,NULL,384)==KS_UNEXPECTED);
    assert(ks_board_read(NULL,light,7,bytes,383)==KS_UNEXPECTED);
    // A null handle is an invalid argument, not a USB disconnect reported by IOKit.
    assert(ks_board_read(NULL,light,7,bytes,384)==KS_UNEXPECTED);
    puts("PASS  three-key filter, HID encoder, lengths, padding, checksum, null buffers (ASan and UBSan)");
    return 0;
}
