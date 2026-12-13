#include "../window_identity.hpp"
#include <cassert>
int main() {
    harbor::WindowConsent consent;
    harbor::WindowIdentity w{1,2,3,4,5};
    assert(!consent.confirm(w,w,1));
    assert(!consent.confirm({}, {},0));
    auto generation = consent.confirm(w,w,2);
    assert(consent.valid(generation,w));
    for (auto other : {harbor::WindowIdentity{2,2,3,4,5},{1,1,3,4,5},{1,2,4,4,5},
                       {1,2,3,3,5},{1,2,3,4,6}}) {
        assert(!consent.valid(generation,other));
        assert(!consent.confirm(w,other,2));
        assert(!consent.valid(generation,w));
        generation = consent.confirm(w,w,2);
    }
    consent.stop();
    assert(!consent.valid(generation,w));
    auto next = consent.confirm(w,w,2);
    assert(!consent.valid(generation,w) && consent.valid(next,w));
}
