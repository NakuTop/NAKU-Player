package com.example.kazumi;
public final class NakuMiniSpanTest {
    public static void main(String[] args) {
        if (NakuMiniSpan.matches(null, 200, null, 300, 400) ||
            NakuMiniSpan.matches("bytes=8-9",206,"bytes 8-9/300",2,400) ||
            !NakuMiniSpan.matches("bytes=8-9",206,"bytes 8-9/400",2,400) ||
            !NakuMiniSpan.matches(null, 200, null, 40000000000L) ||
            !NakuMiniSpan.matches("bytes=39999999998-", 206, "bytes 39999999998-39999999999/40000000000",2) ||
            !NakuMiniSpan.matches("bytes=0-1000",206,"bytes 0-499/500",500) ||
            NakuMiniSpan.matches("bytes=10-",206,"bytes 9-99/100",91) ||
            NakuMiniSpan.matches("bytes=10-",200,null,100) ||
            NakuMiniSpan.matches("bytes=10-",206,"bytes 10-98/100",89) ||
            NakuMiniSpan.matches("bytes=10-50",206,"bytes 10-50/100",42) ||
            NakuMiniSpan.matches("bytes=10-9",206,"bytes 10-9/100",0) ||
            NakuMiniSpan.matches("bytes=10-50",302,null,0)) throw new AssertionError();
        System.out.println("Mini direct ranges passed");
    }
}
