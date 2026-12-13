#include "../picture.hpp"
#include <cassert>
#include <initializer_list>

int main() {
    using namespace harbor;
    auto kind = [](std::initializer_list<uint8_t> bytes) { return classify(bytes); };
    assert(kind({0,0,1,1,0x80})==Picture::disposable);
    assert(kind({0,0,0,1,9,0xf0,0,0,1,1,0x80,0,0,3,1,0})==Picture::disposable);
    assert(kind({0,0,1,1,0x80,0,0,1,0x41,0x80})==Picture::reference);
    assert(kind({0,0,1,0x41,0x80,0,0,1,1,0x80})==Picture::reference);
    for (uint8_t header : {0x65,0x67,0x68,0x06,0x81,0x13})
        assert(kind({0,0,1,header,0x80,0,0,1,1,0x80})==Picture::protectedUnit);
    assert(kind({0,0,1,1})==Picture::protectedUnit);
    assert(kind({0,0,1,1,0,0,1,1,0x80})==Picture::protectedUnit);
    assert(kind({0,0,1,1,0x80,0,0,1})==Picture::protectedUnit);
    assert(kind({0,0,1,1,0,0})==Picture::protectedUnit);
    assert(kind({1,0,0,1,1,0x80})==Picture::protectedUnit);
    assert(delivery(Picture::disposable,12499999)==Delivery::send);
    assert(delivery(Picture::disposable,12500000)==Delivery::skip);
    assert(delivery(Picture::reference,24999999)==Delivery::send);
    assert(delivery(Picture::reference,25000000)==Delivery::reset);
    assert(delivery(Picture::protectedUnit,1000000000)==Delivery::send);
    ExpiryPolicy policy;
    assert(policy.decide(Picture::reference,99999999,false,500000000)==Delivery::send);
    assert(policy.decide(Picture::disposable,30000000,false,500000000)==Delivery::skip);
    assert(ExpiryPolicy{}.decide(Picture::reference,100000000,false,500000000)==Delivery::reset);
    assert(ExpiryPolicy{}.decide(Picture::reference,40000000,false,40000000)==Delivery::reset);
    assert(policy.decide(Picture::reference,30000000,false)==Delivery::reset);
    assert(policy.decide(Picture::reference,100,false)==Delivery::send);
    assert(policy.decide(Picture::protectedUnit,30000000,true)==Delivery::send);
    assert(policy.decide(Picture::reference,30000000,false)==Delivery::send);
    assert(policy.decide(Picture::disposable,30000000,false)==Delivery::skip);
    assert(policy.decide(Picture::reference,8000000,false)==Delivery::send);
    assert(policy.decide(Picture::reference,30000000,false)==Delivery::reset);
}
