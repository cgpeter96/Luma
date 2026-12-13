#import <Cocoa/Cocoa.h>
int main(int argc, const char **argv) {
    @autoreleasepool {
        for(int s=16;s<=512;s*=2){
            if(s==64)continue;
            for(int k=1;k<=2;k++){
                int n=s*k;
                NSBitmapImageRep *rep=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
                CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
                CGContextScaleCTM(ctx,n/1024.,n/1024.);
                NSBezierPath *tile=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(66,66,892,892) xRadius:205 yRadius:205];
                [[[NSGradient alloc]initWithStartingColor:[NSColor colorWithSRGBRed:.06 green:.15 blue:.54 alpha:1] endingColor:[NSColor colorWithSRGBRed:.12 green:.72 blue:1 alpha:1]]drawInBezierPath:tile angle:72];
                [NSColor.whiteColor setStroke];[NSColor.whiteColor setFill];
                NSBezierPath *display=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(203,334,618,418) xRadius:54 yRadius:54];
                display.lineWidth=46;[display stroke];
                [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(369,216,286,46) xRadius:23 yRadius:23]fill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(438,469,148,148)]fill];
                for(int i=0;i<8;i++){
                    double a=i*M_PI/4;
                    NSBezierPath *ray=[NSBezierPath bezierPath];
                    [ray moveToPoint:NSMakePoint(512+119*cos(a),543+119*sin(a))];
                    [ray lineToPoint:NSMakePoint(512+146*cos(a),543+146*sin(a))];
                    ray.lineWidth=30;ray.lineCapStyle=NSLineCapStyleRound;[ray stroke];
                }
                [NSGraphicsContext restoreGraphicsState];
                NSString *file=[NSString stringWithFormat:@"%s/icon_%dx%d%@.png",argv[1],s,s,k==1?@"":@"@2x"];
                [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]writeToFile:file atomically:YES];
            }
        }
    }
}
